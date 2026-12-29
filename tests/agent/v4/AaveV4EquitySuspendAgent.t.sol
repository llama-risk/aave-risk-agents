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
      ISpokeConfigurator.updateDynamicReserveConfig.selector,
      allowed
    );
  }

  function test_suspend() public {
    assertFalse(_valid(RESTORE));
    assertTrue(_run(SUSPEND));

    assertEq(_spoke.getReserve(RESERVE_ID).dynamicConfigKey, 1);
    assertEq(abi.encode(_config(1)), abi.encode(ISpoke.DynamicReserveConfig(0, 105_00, 10_00)));
    assertEq(_config(0).collateralFactor, CF);
    assertEq(_suspension(), abi.encode(uint32(1), uint32(0)));
    assertFalse(_valid(SUSPEND));
  }

  function test_suspend_invalidWhenLatestCfIsZero() public {
    _configurator.addCollateralFactor(address(_spoke), RESERVE_ID, 0);
    assertFalse(_valid(SUSPEND));
  }

  function test_restore_writesReplacedKeysCurrentCf() public {
    _run(SUSPEND);
    _configurator.updateCollateralFactor(address(_spoke), RESERVE_ID, 0, 60_00);

    assertTrue(_run(RESTORE));
    assertEq(_config(1).collateralFactor, 60_00);
    assertEq(_suspension(), abi.encode(uint32(0), uint32(0)));
    assertFalse(_valid(RESTORE));
  }

  function test_restore_afterGovernanceKey_restoresAgentKey() public {
    _run(SUSPEND);
    _configurator.addCollateralFactor(address(_spoke), RESERVE_ID, 50_00);

    assertTrue(_run(RESTORE));
    assertEq(_config(1).collateralFactor, CF);
    assertEq(_config(2).collateralFactor, 50_00);
    assertEq(_spoke.getReserve(RESERVE_ID).dynamicConfigKey, 2);
    assertEq(_suspension(), abi.encode(uint32(0), uint32(0)));
    assertFalse(_valid(RESTORE));
  }

  function test_suspendAgain_afterGovernanceKey_restoresAgentKeyFirst() public {
    _run(SUSPEND);
    _configurator.addCollateralFactor(address(_spoke), RESERVE_ID, 50_00);

    assertTrue(_run(SUSPEND));
    assertEq(_config(1).collateralFactor, CF);
    assertEq(_spoke.getReserve(RESERVE_ID).dynamicConfigKey, 3);
    assertEq(_config(3).collateralFactor, 0);
    assertEq(_suspension(), abi.encode(uint32(3), uint32(2)));

    assertTrue(_run(RESTORE));
    assertEq(_config(3).collateralFactor, 50_00);
  }

  function test_suspendAgain_duringHold() public {
    _run(SUSPEND);
    _configurator.addCollateralFactor(address(_spoke), RESERVE_ID, 50_00);
    _adapter.setHold(block.timestamp + 1 days, block.timestamp + 1 days + 8 hours, 2e18);
    assertTrue(_valid(SUSPEND));
    assertFalse(_valid(RESTORE));

    vm.warp(block.timestamp + 1 days);
    assertFalse(_valid(RESTORE));
    assertTrue(_run(SUSPEND));
    assertEq(_config(1).collateralFactor, CF);
    assertEq(_spoke.getReserve(RESERVE_ID).dynamicConfigKey, 3);
    assertEq(_config(3).collateralFactor, 0);
    assertFalse(_valid(RESTORE));
  }

  function test_restore_copiesReplacedKeysFullConfig() public {
    _run(SUSPEND);
    ISpoke.DynamicReserveConfig memory config = ISpoke.DynamicReserveConfig(70_00, 120_00, 10_00);
    _configurator.updateDynamicReserveConfig(address(_spoke), RESERVE_ID, 0, config);
    assertTrue(_run(RESTORE));
    assertEq(abi.encode(_config(1)), abi.encode(config));

    _run(SUSPEND);
    // CF 85% doesn't fit the suspended key's 120% bonus, so the CF alone would revert
    config = ISpoke.DynamicReserveConfig(85_00, 110_00, 5_00);
    _configurator.updateDynamicReserveConfig(address(_spoke), RESERVE_ID, 1, config);
    assertTrue(_run(RESTORE));
    assertEq(abi.encode(_config(2)), abi.encode(config));
  }

  function test_keyAddedAtZeroCfWhileSuspended_staysAtZero() public {
    _run(SUSPEND);
    // addMaxLiquidationBonus and addLiquidationFee copy the latest key's CF, 0 here
    _configurator.addCollateralFactor(address(_spoke), RESERVE_ID, 0);
    assertTrue(_run(RESTORE));
    assertEq(_config(1).collateralFactor, CF);
    assertEq(_spoke.getReserve(RESERVE_ID).dynamicConfigKey, 2);
    assertEq(_config(2).collateralFactor, 0);
    assertFalse(_valid(RESTORE));
    assertFalse(_valid(SUSPEND));
  }

  function test_restore_invalidWhenReplacedKeyUnreadable() public {
    _run(SUSPEND);
    vm.mockCallRevert(
      address(_spoke),
      abi.encodeCall(_spoke.getDynamicReserveConfig, (RESERVE_ID, 0)),
      ''
    );
    assertFalse(_valid(RESTORE));
  }

  function test_restore_blockedWhileHoldScheduledOrHolding() public {
    _run(SUSPEND);
    _adapter.setHold(block.timestamp + 1 days, block.timestamp + 1 days + 8 hours, 2e18);
    assertFalse(_valid(RESTORE));

    vm.warp(block.timestamp + 1 days);
    assertFalse(_valid(RESTORE));

    vm.warp(block.timestamp + 30 days);
    assertFalse(_valid(RESTORE));
    _adapter.release();
    assertTrue(_valid(RESTORE));
  }

  function test_governanceCfOnOwnKey_endsSuspension() public {
    _run(SUSPEND);
    _configurator.updateCollateralFactor(address(_spoke), RESERVE_ID, 1, 60_00);
    assertFalse(_valid(RESTORE));
    assertTrue(_valid(SUSPEND));
  }

  function test_suspendAgain_usesNewKey() public {
    _run(SUSPEND);
    _run(RESTORE);
    assertTrue(_run(SUSPEND));

    assertEq(_spoke.getReserve(RESERVE_ID).dynamicConfigKey, 2);
    assertEq(_config(1).collateralFactor, CF);
    assertEq(_config(2).collateralFactor, 0);
    assertEq(_suspension(), abi.encode(uint32(2), uint32(1)));
  }

  function test_restore_needsOwnPermission() public {
    assertTrue(_run(SUSPEND));
    assertTrue(_valid(RESTORE));
    _allow(
      address(_agent),
      address(_configurator),
      ISpokeConfigurator.updateDynamicReserveConfig.selector,
      false
    );
    assertFalse(_valid(RESTORE));
  }

  function test_restore_needsConfiguratorPermissionOnSpoke() public {
    assertTrue(_run(SUSPEND));
    assertTrue(_valid(RESTORE));
    _allow(
      address(_configurator),
      address(_spoke),
      ISpoke.updateDynamicReserveConfig.selector,
      false
    );
    assertFalse(_valid(RESTORE));
  }

  function test_suspend_needsConfiguratorPermissionOnSpoke() public {
    assertTrue(_valid(SUSPEND));
    _allow(address(_configurator), address(_spoke), ISpoke.addDynamicReserveConfig.selector, false);
    assertFalse(_valid(SUSPEND));
  }

  function _config(uint32 key) internal view returns (ISpoke.DynamicReserveConfig memory) {
    return _spoke.getDynamicReserveConfig(RESERVE_ID, key);
  }

  function _suspension() internal view returns (bytes memory) {
    (uint32 key, uint32 replacedKey) = _suspendAgent.suspensions(_market);
    return abi.encode(key, replacedKey);
  }
}
