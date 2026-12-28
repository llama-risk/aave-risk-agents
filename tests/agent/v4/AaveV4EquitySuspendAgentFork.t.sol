// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {AaveV4EquitySuspendAgent} from '../../../src/contracts/agent/v4/AaveV4EquitySuspendAgent.sol';
import {IHub} from '../../../src/contracts/dependencies/v4/IHub.sol';
import {ISpoke} from '../../../src/contracts/dependencies/v4/ISpoke.sol';
import {ISpokeConfigurator} from '../../../src/contracts/dependencies/v4/ISpokeConfigurator.sol';
import {AaveV4BaseFork, ISpokeUser} from './AaveV4ForkTestBase.sol';
import {AaveV4EquityForkTestBase} from './AaveV4EquityForkTestBase.sol';

contract AaveV4EquitySuspendAgent_BaseForkTest is AaveV4EquityForkTestBase('EquitySuspendUpdate') {
  function _deployAgent() internal override returns (address) {
    return
      address(
        new AaveV4EquitySuspendAgent(
          address(_agentHub),
          address(_rangeValidationModule),
          CONFIGURATOR
        )
      );
  }

  function _postSetup() internal override {
    super._postSetup();
    _grantSuspendRoles(_agent);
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
    assertEq(_latestKey(), key + 1);
    assertEq(_cf(key + 1), NVDA_CF);
    vm.prank(user);
    ISpokeUser(SPOKE).borrow(usdc, 100e6, user);
  }

  function test_restore_copiesGovernanceChange() public {
    uint32 key = _latestKey();
    assertTrue(_send(_agentId, 'EquitySuspendUpdate', abi.encode(uint256(1))));

    ISpokeConfigurator configurator = ISpokeConfigurator(CONFIGURATOR);
    ISpoke.DynamicReserveConfig memory config = ISpoke(SPOKE).getDynamicReserveConfig(
      _reserveId,
      key + 1
    );
    config.maxLiquidationBonus = 107_00;
    // the agent holds the configurator role the change needs
    vm.startPrank(_agent);
    vm.expectRevert(bytes4(keccak256('InvalidCollateralFactor()')));
    configurator.updateDynamicReserveConfig(SPOKE, _reserveId, key + 1, config);

    config = ISpoke.DynamicReserveConfig(80_00, 107_00, 5_00);
    configurator.updateDynamicReserveConfig(SPOKE, _reserveId, key, config);
    vm.stopPrank();

    assertTrue(_send(_agentId, 'EquitySuspendUpdate', abi.encode(uint256(0))));
    assertEq(
      abi.encode(ISpoke(SPOKE).getDynamicReserveConfig(_reserveId, key + 1)),
      abi.encode(config)
    );
  }

  function test_refusedRestore_expiresBeforeTheHoldEnds() public {
    assertTrue(_send(_agentId, 'EquitySuspendUpdate', abi.encode(uint256(1))));
    _adapter.setHold(block.timestamp + 1 days, block.timestamp + 1 days, 2e18);
    assertFalse(_send(_agentId, 'EquitySuspendUpdate', abi.encode(uint256(0))));

    vm.warp(block.timestamp + 5 minutes + 1);
    _adapter.cancelHold();
    assertFalse(_checkAndExecute(_agentId));
    assertEq(_cf(_latestKey()), 0);
  }
}
