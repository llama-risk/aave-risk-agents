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
}
