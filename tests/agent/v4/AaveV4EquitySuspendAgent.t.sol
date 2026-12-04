// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {RangeValidationModule} from 'chaos-agents/src/contracts/modules/RangeValidationModule.sol';

import {AaveV4EquitySuspendAgent} from '../../../src/contracts/agent/v4/AaveV4EquitySuspendAgent.sol';
import {ISpokeConfigurator} from '../../../src/contracts/dependencies/v4/ISpokeConfigurator.sol';
import {ISpoke} from '../../../src/contracts/dependencies/v4/ISpoke.sol';
import {AaveV4EquityAgentTestBase} from './AaveV4EquityAgentTestBase.sol';

contract AaveV4EquitySuspendAgent_Test is AaveV4EquityAgentTestBase('EquitySuspendUpdate') {
  AaveV4EquitySuspendAgent internal _suspendAgent;
  bytes internal constant SUSPEND = abi.encode(uint256(1));
  bytes internal constant RESTORE = abi.encode(uint256(0));

  function _newAgent() internal override returns (address) {
    _suspendAgent = new AaveV4EquitySuspendAgent(
      address(_agentHub),
      address(new RangeValidationModule()),
      address(_configurator)
    );
    return address(_suspendAgent);
  }

  function _validValue() internal pure override returns (bytes memory) {
    return SUSPEND;
  }

  function _grantRoles(address agent, bool allowed) internal override {
    _allow(agent, address(_configurator), ISpokeConfigurator.addCollateralFactor.selector, allowed);
    _allow(
      agent,
      address(_configurator),
      ISpokeConfigurator.updateCollateralFactor.selector,
      allowed
    );
  }

  function test_suspend() public {
    assertFalse(_valid(RESTORE));
    assertTrue(_run(SUSPEND));

    assertEq(_spoke.getReserve(RESERVE_ID).dynamicConfigKey, 1);
    assertEq(abi.encode(_config(1)), abi.encode(ISpoke.DynamicReserveConfig(0, 105_00, 10_00)));
    assertEq(_config(0).collateralFactor, CF);
    assertEq(_suspension(), abi.encode(uint32(1), CF));
    assertFalse(_valid(SUSPEND));
  }

  function test_suspend_invalidWhenLatestCfIsZero() public {
    _configurator.updateCollateralFactor(address(_spoke), RESERVE_ID, 0, 0);
    assertFalse(_valid(SUSPEND));
  }

  function test_restore_writesSavedCfOnOwnKey() public {
    _run(SUSPEND);
    _configurator.addCollateralFactor(address(_spoke), RESERVE_ID, 0);
    _configurator.updateCollateralFactor(address(_spoke), RESERVE_ID, 2, 50_00);

    assertTrue(_run(RESTORE));
    assertEq(_config(0).collateralFactor, CF);
    assertEq(_config(1).collateralFactor, CF);
    assertEq(_config(2).collateralFactor, 50_00);
    assertEq(_suspension(), abi.encode(uint32(0), uint16(0)));
    assertFalse(_valid(RESTORE));
  }

  function test_restore_blockedWhileHolding() public {
    _run(SUSPEND);
    _adapter.setHold(block.timestamp, block.timestamp + 8 hours, 2e18);
    assertFalse(_valid(RESTORE));

    vm.warp(block.timestamp + 30 days);
    assertFalse(_valid(RESTORE));
    _adapter.release();
    assertTrue(_valid(RESTORE));
  }

  function test_restore_keepsGovernanceCf() public {
    _run(SUSPEND);
    _configurator.updateCollateralFactor(address(_spoke), RESERVE_ID, 1, 60_00);

    assertTrue(_run(RESTORE));
    assertEq(_config(1).collateralFactor, 60_00);
    assertEq(_suspension(), abi.encode(uint32(0), uint16(0)));
  }

  function test_suspendAgain_usesNewKey() public {
    _run(SUSPEND);
    _run(RESTORE);
    assertTrue(_run(SUSPEND));

    assertEq(_spoke.getReserve(RESERVE_ID).dynamicConfigKey, 2);
    assertEq(_config(1).collateralFactor, CF);
    assertEq(_config(2).collateralFactor, 0);
    assertEq(_suspension(), abi.encode(uint32(2), CF));
  }

  function _config(uint32 key) internal view returns (ISpoke.DynamicReserveConfig memory) {
    return _spoke.getDynamicReserveConfig(RESERVE_ID, key);
  }

  function _suspension() internal view returns (bytes memory) {
    (uint32 key, uint16 collateralFactor) = _suspendAgent.suspensions(_market);
    return abi.encode(key, collateralFactor);
  }
}
