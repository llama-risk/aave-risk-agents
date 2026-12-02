// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {IAgentConfigurator} from 'chaos-agents/src/interfaces/IAgentHub.sol';
import {IRiskOracle} from 'chaos-agents/src/contracts/dependencies/IRiskOracle.sol';
import {BaseAgentTest} from 'chaos-agents/tests/agent/BaseAgentTest.sol';

import {BaseAaveV4Agent} from '../../../src/contracts/agent/v4/BaseAaveV4Agent.sol';
import {ISpoke} from '../../../src/contracts/dependencies/v4/ISpoke.sol';
import {AccessManagerMock, HubMock, ReserveSourceOracleMock, SpokeConfiguratorMock, SpokeMock} from './mocks/AaveV4Mocks.sol';
import {EquityAdapterMock} from './mocks/AaveV4EquityMocks.sol';

abstract contract AaveV4EquityAgentTestBase is BaseAgentTest {
  address internal constant ASSET = address(0xA55E7);
  uint256 internal constant ASSET_ID = 3;
  uint256 internal constant RESERVE_ID = 5;
  uint16 internal constant CF = 70_00;

  AccessManagerMock internal _accessManager;
  SpokeConfiguratorMock internal _configurator;
  HubMock internal _hub;
  SpokeMock internal _spoke;
  ReserveSourceOracleMock internal _oracle;
  EquityAdapterMock internal _adapter;
  address internal _market;

  constructor(string memory updateType) BaseAgentTest(updateType) {}

  function _newAgent() internal virtual returns (address);

  /// @dev Value valid in the current state; may set up state to get there.
  function _validValue() internal virtual returns (bytes memory);

  function _grantRoles(address agent, bool allowed) internal virtual;

  function _deployAgent() internal override returns (address agent) {
    _accessManager = new AccessManagerMock();
    _configurator = new SpokeConfiguratorMock(address(_accessManager));
    _hub = new HubMock();
    _spoke = new SpokeMock();
    _oracle = new ReserveSourceOracleMock();
    _adapter = new EquityAdapterMock(address(_accessManager), ASSET);

    _hub.listAsset(ASSET, ASSET_ID);
    _hub.listSpoke(ASSET_ID, address(_spoke));
    _spoke.addReserve(address(_hub), ASSET_ID, RESERVE_ID);
    _spoke.setAuthority(address(_accessManager));
    _spoke.setOracle(address(_oracle));
    _oracle.setReserveSource(RESERVE_ID, address(_adapter));
    _spoke.setDynamicReserveConfig(RESERVE_ID, 0, ISpoke.DynamicReserveConfig(CF, 105_00, 10_00));
    bytes4[3] memory spokeSelectors = [
      ISpoke.updateReserveConfig.selector,
      ISpoke.addDynamicReserveConfig.selector,
      ISpoke.updateDynamicReserveConfig.selector
    ];
    for (uint256 i = 0; i < spokeSelectors.length; i++) {
      _allow(address(_configurator), address(_spoke), spokeSelectors[i], true);
    }

    agent = _newAgent();
    _market = BaseAaveV4Agent(agent).marketId(address(_hub), address(_spoke), ASSET);
    _grantRoles(agent, true);
  }

  function _customiseAgentConfig(
    IAgentConfigurator.AgentRegistrationInput memory config
  ) internal view override returns (IAgentConfigurator.AgentRegistrationInput memory) {
    config.isMarketsFromAgentEnabled = false;
    config.allowedMarkets = _addressToArray(_market);
    config.minimumDelay = 0;
    return config;
  }

  function test_getters() public view {
    assertEq(BaseAaveV4Agent(address(_agent)).getUpdateType(), _updateType);
    assertEq(BaseAaveV4Agent(address(_agent)).CONFIGURATOR(), address(_configurator));
  }

  function test_validate_rejectsBadEnvelope() public {
    bytes memory value = _validValue();
    assertTrue(_valid(value));

    IRiskOracle.RiskParameterUpdate memory update = _update(value);
    update.updateType = 'Other';
    assertFalse(_agent.validate(_agentId, _agentContext, update));
    update = _update(value);
    update.market = address(0xdead);
    assertFalse(_agent.validate(_agentId, _agentContext, update));

    assertFalse(_valid(''));
    assertFalse(_valid(abi.encode(uint256(2))));

    address other = address(0xB0B);
    update.market = BaseAaveV4Agent(address(_agent)).marketId(
      address(_hub),
      address(_spoke),
      other
    );
    update.newValue = abi.encode(address(_hub), address(_spoke), other, value);
    assertFalse(_agent.validate(_agentId, _agentContext, update));
  }

  function test_validate_rejectsSourceNotAdapter() public {
    bytes memory value = _validValue();
    _oracle.setReserveSource(RESERVE_ID, address(0xdead));
    assertFalse(_valid(value));
    _oracle.setReserveSource(
      RESERVE_ID,
      address(new EquityAdapterMock(address(_accessManager), address(0xB0B)))
    );
    assertFalse(_valid(value));
  }

  function test_check_skipsWithoutRole() public {
    bytes memory value = _validValue();
    _grantRoles(address(_agent), false);
    _publish(value);
    assertFalse(_checkAndPerformAutomation(_agentId));
  }

  function test_inject_revertsWhenInvalid() public {
    IRiskOracle.RiskParameterUpdate memory update = _update(abi.encode(uint256(2)));
    vm.prank(address(_agentHub));
    vm.expectRevert(BaseAaveV4Agent.InvalidUpdate.selector);
    _agent.inject(_agentId, _agentContext, update);
  }

  function _allow(address caller, address target, bytes4 selector, bool allowed) internal {
    _accessManager.setCanCall(caller, target, selector, allowed, 0);
  }

  function _update(
    bytes memory value
  ) internal view returns (IRiskOracle.RiskParameterUpdate memory update) {
    update.timestamp = block.timestamp;
    update.newValue = abi.encode(address(_hub), address(_spoke), ASSET, value);
    update.updateType = _updateType;
    update.updateId = 1;
    update.market = _market;
  }

  function _valid(bytes memory value) internal view returns (bool) {
    return _agent.validate(_agentId, _agentContext, _update(value));
  }

  function _publish(bytes memory value) internal {
    vm.prank(_riskOracleOwner);
    _riskOracle.publishRiskParameterUpdate(
      'ref',
      abi.encode(address(_hub), address(_spoke), ASSET, value),
      _updateType,
      _market,
      ''
    );
  }

  function _run(bytes memory value) internal returns (bool) {
    _publish(value);
    return _checkAndPerformAutomation(_agentId);
  }
}
