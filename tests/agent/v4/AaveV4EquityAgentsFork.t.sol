// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {AaveV4EquityAdapterAgent} from '../../../src/contracts/agent/v4/AaveV4EquityAdapterAgent.sol';
import {AaveV4EquityPauseAgent} from '../../../src/contracts/agent/v4/AaveV4EquityPauseAgent.sol';
import {AaveV4EquitySuspendAgent} from '../../../src/contracts/agent/v4/AaveV4EquitySuspendAgent.sol';
import {IEquityMultiplierAdapter} from '../../../src/contracts/dependencies/adapters/IEquityMultiplierAdapter.sol';
import {IHub} from '../../../src/contracts/dependencies/v4/IHub.sol';
import {ISpoke} from '../../../src/contracts/dependencies/v4/ISpoke.sol';
import {ISpokeConfigurator} from '../../../src/contracts/dependencies/v4/ISpokeConfigurator.sol';
import {AaveV4ForkTestBase, AaveV4BaseFork, IAccessManagerLike, ISpokeUser} from './AaveV4ForkTestBase.sol';
import {EquityAdapterMock} from './mocks/AaveV4EquityMocks.sol';

contract AaveV4EquityAgents_BaseForkTest is AaveV4ForkTestBase('EquitySuspendUpdate') {
  address internal constant HUB = AaveV4BaseFork.EQUITIES_HUB;
  address internal constant SPOKE = AaveV4BaseFork.MAG7_SPOKE;
  address internal constant CONFIGURATOR = AaveV4BaseFork.SPOKE_CONFIGURATOR;
  address internal constant NVDA = AaveV4BaseFork.NVDAc;
  uint64 internal constant ADAPTER_AGENT_ROLE = 7000;
  uint16 internal constant NVDA_CF = 70_00;

  AaveV4EquitySuspendAgent internal _suspendAgent;
  AaveV4EquityPauseAgent internal _pauseAgent;
  AaveV4EquityAdapterAgent internal _adapterAgent;
  uint256 internal _pauseAgentId;
  uint256 internal _adapterAgentId;
  EquityAdapterMock internal _adapter;
  uint256 internal _reserveId;

  function _deployAgent() internal override returns (address) {
    _suspendAgent = new AaveV4EquitySuspendAgent(
      address(_agentHub),
      address(_rangeValidationModule),
      CONFIGURATOR
    );
    _pauseAgent = new AaveV4EquityPauseAgent(
      address(_agentHub),
      address(_rangeValidationModule),
      CONFIGURATOR
    );
    _adapterAgent = new AaveV4EquityAdapterAgent(
      address(_agentHub),
      address(_rangeValidationModule),
      CONFIGURATOR
    );
    return address(_suspendAgent);
  }

  function _allowedMarkets() internal pure override returns (address[] memory markets) {
    markets = new address[](1);
    markets[0] = _marketId(HUB, SPOKE, NVDA);
  }

  function _minimumDelay() internal pure override returns (uint256) {
    return 0;
  }

  function _postSetup() internal override {
    _pauseAgentId = _addAgent(address(_pauseAgent), 'EquityPauseUpdate');
    _adapterAgentId = _addAgent(address(_adapterAgent), 'EquityAdapterUpdate');

    _grantRole(CONFIGURATOR, ISpokeConfigurator.addCollateralFactor.selector, _agent);
    _grantRole(CONFIGURATOR, ISpokeConfigurator.updateCollateralFactor.selector, _agent);
    _grantRole(CONFIGURATOR, ISpokeConfigurator.pauseReserve.selector, address(_pauseAgent));
    _grantRole(CONFIGURATOR, ISpokeConfigurator.updatePaused.selector, address(_pauseAgent));

    _reserveId = ISpoke(SPOKE).getReserveId(HUB, IHub(HUB).getAssetId(NVDA));
    _adapter = new EquityAdapterMock(AaveV4BaseFork.ACCESS_MANAGER, NVDA);
    _setReserveSource(SPOKE, _reserveId, address(_adapter));

    bytes4[] memory selectors = new bytes4[](3);
    selectors[0] = IEquityMultiplierAdapter.openGate.selector;
    selectors[1] = IEquityMultiplierAdapter.closeGate.selector;
    selectors[2] = IEquityMultiplierAdapter.scheduleHold.selector;
    _grantTargetRole(address(_adapter), selectors, ADAPTER_AGENT_ROLE, address(_adapterAgent));
  }

  function test_cfZeroKeyRestoresInPlace() public {
    address governance = makeAddr('governance');
    _grantRole(CONFIGURATOR, ISpokeConfigurator.addCollateralFactor.selector, governance);
    assertEq(_cf(_latestKey()), NVDA_CF);

    vm.startPrank(governance);
    uint32 key = ISpokeConfigurator(CONFIGURATOR).addCollateralFactor(SPOKE, _reserveId, 0);
    assertEq(_cf(key), 0);
    ISpokeConfigurator(CONFIGURATOR).updateCollateralFactor(SPOKE, _reserveId, key, NVDA_CF);
    vm.stopPrank();

    assertEq(_latestKey(), key);
    assertEq(_cf(key), NVDA_CF);
  }

  function test_suspendAndRestore_gateNewBorrows() public {
    address user = makeAddr('user');
    _supplyCollateral(HUB, SPOKE, NVDA, user, 10e8);
    uint32 key = _latestKey();
    uint256 usdc = ISpoke(SPOKE).getReserveId(HUB, IHub(HUB).getAssetId(AaveV4BaseFork.USDC));

    assertTrue(_send(_agentId, 'EquitySuspendUpdate', abi.encode(uint256(1))));
    assertEq(_latestKey(), key + 1);
    assertEq(_cf(key + 1), 0);
    vm.prank(user);
    vm.expectRevert(bytes4(keccak256('HealthFactorBelowThreshold()')));
    ISpokeUser(SPOKE).borrow(usdc, 100e6, user);

    assertTrue(_send(_agentId, 'EquitySuspendUpdate', abi.encode(uint256(0))));
    assertEq(_cf(key + 1), NVDA_CF);
    vm.prank(user);
    ISpokeUser(SPOKE).borrow(usdc, 100e6, user);
  }

  function test_splitWindow_pauseThenUnpauseAfterRelease() public {
    uint256 at = block.timestamp + 1 days;
    assertTrue(
      _send(_adapterAgentId, 'EquityAdapterUpdate', abi.encode(2, at, at + 8 hours, 2e18))
    );

    vm.warp(at);
    assertTrue(_send(_agentId, 'EquitySuspendUpdate', abi.encode(uint256(1))));
    assertTrue(_send(_pauseAgentId, 'EquityPauseUpdate', abi.encode(uint256(1))));
    assertTrue(ISpoke(SPOKE).getReserveConfig(_reserveId).paused);
    assertEq(_cf(_latestKey()), 0);
    (, , , uint256 heldShare) = _adapter.scheduledHold();
    assertGt(heldShare, 0);

    assertFalse(_send(_agentId, 'EquitySuspendUpdate', abi.encode(uint256(0))));
    assertFalse(_send(_pauseAgentId, 'EquityPauseUpdate', abi.encode(uint256(0))));

    vm.warp(at + 8 hours);
    assertTrue(_send(_adapterAgentId, 'EquityAdapterUpdate', abi.encode(3, 0, 0, 0)));
    (bool holding, bool released) = _adapter.holdStatus();
    assertTrue(released && !holding);

    assertTrue(_checkAndExecute(_pauseAgentId));
    assertTrue(_checkAndExecute(_agentId));
    assertFalse(ISpoke(SPOKE).getReserveConfig(_reserveId).paused);
    assertEq(_cf(_latestKey()), NVDA_CF);
  }

  function test_adapterAgent_opensAndClosesGate() public {
    uint256 expiresAt = block.timestamp + 3 days;
    assertTrue(
      _send(_adapterAgentId, 'EquityAdapterUpdate', abi.encode(0, 0.001e18, expiresAt, 0))
    );
    (uint256 step, , uint256 gateExpiresAt) = _adapter.gate();
    assertEq(abi.encode(step, gateExpiresAt), abi.encode(0.001e18, expiresAt));

    IAccessManagerLike accessManager = IAccessManagerLike(AaveV4BaseFork.ACCESS_MANAGER);
    vm.prank(accessManager.getRoleMember(0, 0));
    accessManager.revokeRole(ADAPTER_AGENT_ROLE, address(_adapterAgent));
    assertFalse(_send(_adapterAgentId, 'EquityAdapterUpdate', abi.encode(1, 0, 0, 0)));

    vm.warp(expiresAt);
    assertTrue(_send(_adapterAgentId, 'EquityAdapterUpdate', abi.encode(1, 0, 0, 0)));
    (, , gateExpiresAt) = _adapter.gate();
    assertEq(gateExpiresAt, 0);
  }

  function _send(
    uint256 agentId,
    string memory updateType,
    bytes memory value
  ) internal returns (bool) {
    _publish(updateType, HUB, SPOKE, NVDA, value);
    return _checkAndExecute(agentId);
  }

  function _latestKey() internal view returns (uint32) {
    return ISpoke(SPOKE).getReserve(_reserveId).dynamicConfigKey;
  }

  function _cf(uint32 key) internal view returns (uint16) {
    return ISpoke(SPOKE).getDynamicReserveConfig(_reserveId, key).collateralFactor;
  }
}
