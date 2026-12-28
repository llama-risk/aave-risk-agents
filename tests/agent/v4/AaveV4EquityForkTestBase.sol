// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {IEquityMultiplierAdapter} from '../../../src/contracts/dependencies/adapters/IEquityMultiplierAdapter.sol';
import {IHub} from '../../../src/contracts/dependencies/v4/IHub.sol';
import {ISpoke} from '../../../src/contracts/dependencies/v4/ISpoke.sol';
import {ISpokeConfigurator} from '../../../src/contracts/dependencies/v4/ISpokeConfigurator.sol';
import {AaveV4ForkTestBase, AaveV4BaseFork} from './AaveV4ForkTestBase.sol';
import {EquityAdapterMock} from './mocks/AaveV4EquityMocks.sol';

abstract contract AaveV4EquityForkTestBase is AaveV4ForkTestBase {
  address internal constant HUB = AaveV4BaseFork.EQUITIES_HUB;
  address internal constant SPOKE = AaveV4BaseFork.MAG7_SPOKE;
  address internal constant CONFIGURATOR = AaveV4BaseFork.SPOKE_CONFIGURATOR;
  address internal constant NVDA = AaveV4BaseFork.NVDAc;
  uint64 internal constant ADAPTER_AGENT_ROLE = 7000;
  uint16 internal constant NVDA_CF = 70_00;

  EquityAdapterMock internal _adapter;
  uint256 internal _reserveId;

  constructor(string memory updateType) AaveV4ForkTestBase(updateType) {}

  function _allowedMarkets() internal pure override returns (address[] memory markets) {
    markets = new address[](1);
    markets[0] = _marketId(HUB, SPOKE, NVDA);
  }

  function _minimumDelay() internal pure override returns (uint256) {
    return 0;
  }

  /// @dev Short, so an update the agent refused can't run long after the workflow stopped asking for it
  function _expirationPeriod() internal pure override returns (uint256) {
    return 5 minutes;
  }

  function _postSetup() internal virtual override {
    _reserveId = ISpoke(SPOKE).getReserveId(HUB, IHub(HUB).getAssetId(NVDA));
    _adapter = new EquityAdapterMock(AaveV4BaseFork.ACCESS_MANAGER, NVDA);
    _setReserveSource(SPOKE, _reserveId, address(_adapter));
  }

  function _grantAdapterRole(address agent) internal {
    bytes4[] memory selectors = new bytes4[](4);
    selectors[0] = IEquityMultiplierAdapter.openGate.selector;
    selectors[1] = IEquityMultiplierAdapter.closeGate.selector;
    selectors[2] = IEquityMultiplierAdapter.scheduleHold.selector;
    selectors[3] = IEquityMultiplierAdapter.hold.selector;
    _grantTargetRole(address(_adapter), selectors, ADAPTER_AGENT_ROLE, agent);
  }

  function _grantSuspendRoles(address agent) internal {
    _grantRole(CONFIGURATOR, ISpokeConfigurator.addCollateralFactor.selector, agent);
    _grantRole(CONFIGURATOR, ISpokeConfigurator.updateDynamicReserveConfig.selector, agent);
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
