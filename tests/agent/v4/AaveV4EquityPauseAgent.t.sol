// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {RangeValidationModule} from 'chaos-agents/src/contracts/modules/RangeValidationModule.sol';

import {AaveV4EquityPauseAgent} from '../../../src/contracts/agent/v4/AaveV4EquityPauseAgent.sol';
import {ISpokeConfigurator} from '../../../src/contracts/dependencies/v4/ISpokeConfigurator.sol';
import {AaveV4EquityAgentTestBase} from './AaveV4EquityAgentTestBase.sol';

contract AaveV4EquityPauseAgent_Test is AaveV4EquityAgentTestBase('EquityPauseUpdate') {
  AaveV4EquityPauseAgent internal _pauseAgent;
  bytes internal constant PAUSE = abi.encode(uint256(1));
  bytes internal constant UNPAUSE = abi.encode(uint256(0));

  function _newAgent() internal override returns (address) {
    _pauseAgent = new AaveV4EquityPauseAgent(
      address(_agentHub),
      address(new RangeValidationModule()),
      address(_configurator)
    );
    return address(_pauseAgent);
  }

  function _validValue() internal override returns (bytes memory) {
    _adapter.setHold(block.timestamp, block.timestamp + 8 hours, 2e18);
    return PAUSE;
  }

  function _grantRoles(address agent, bool allowed) internal override {
    _allow(agent, address(_configurator), ISpokeConfigurator.pauseReserve.selector, allowed);
    _allow(agent, address(_configurator), ISpokeConfigurator.updatePaused.selector, allowed);
  }

  function test_pause_onlyWhileHolding() public {
    assertFalse(_valid(PAUSE));
    _adapter.setHold(block.timestamp + 1 hours, block.timestamp + 8 hours, 2e18);
    assertFalse(_valid(PAUSE));

    vm.warp(block.timestamp + 1 hours);
    assertTrue(_run(PAUSE));
    assertTrue(_paused());
    assertTrue(_pauseAgent.pausedByAgent(_market));
    (, , , uint256 heldShare) = _adapter.scheduledHold();
    assertEq(heldShare, 180e8);
    assertFalse(_valid(PAUSE));
  }

  function test_unpause_afterRelease() public {
    _run(_validValue());
    assertFalse(_valid(UNPAUSE));

    vm.warp(block.timestamp + 8 hours);
    _adapter.release();
    assertTrue(_run(UNPAUSE));
    assertFalse(_paused());
    assertFalse(_pauseAgent.pausedByAgent(_market));
    assertFalse(_valid(UNPAUSE));
  }

  function test_unpause_invalidWithoutRelease() public {
    _run(_validValue());
    _adapter.setHold(block.timestamp - 4 days, block.timestamp - 4 days, 2e18);
    assertFalse(_valid(UNPAUSE));
  }

  function test_unpause_onlyOwnPause() public {
    _configurator.pauseReserve(address(_spoke), RESERVE_ID);
    _adapter.setHold(block.timestamp, block.timestamp, 2e18);
    _adapter.release();
    assertFalse(_valid(UNPAUSE));
  }

  function test_sync_forgetsPauseLiftedByGovernance() public {
    _run(_validValue());
    vm.expectRevert(AaveV4EquityPauseAgent.ReserveStillPaused.selector);
    _pauseAgent.sync(address(_hub), address(_spoke), ASSET);

    _configurator.updatePaused(address(_spoke), RESERVE_ID, false);
    _pauseAgent.sync(address(_hub), address(_spoke), ASSET);
    assertFalse(_pauseAgent.pausedByAgent(_market));

    _configurator.pauseReserve(address(_spoke), RESERVE_ID);
    vm.warp(block.timestamp + 8 hours);
    _adapter.release();
    assertFalse(_valid(UNPAUSE));
  }

  function test_invalidWhenReadsFail() public {
    bytes memory value = _validValue();
    vm.mockCall(address(_adapter), abi.encodeCall(_adapter.holdStatus, ()), abi.encode(2, 0));
    assertFalse(_valid(value));
    vm.clearMockedCalls();
    vm.mockCallRevert(
      address(_spoke),
      abi.encodeWithSelector(_spoke.getReserveConfig.selector),
      ''
    );
    assertFalse(_valid(value));
  }

  function _paused() internal view returns (bool) {
    return _spoke.getReserveConfig(RESERVE_ID).paused;
  }
}
