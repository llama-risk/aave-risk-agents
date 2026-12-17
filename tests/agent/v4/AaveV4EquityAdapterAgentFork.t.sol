// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {AaveV4EquityAdapterAgent} from '../../../src/contracts/agent/v4/AaveV4EquityAdapterAgent.sol';
import {AaveV4BaseFork, IAccessManagerLike} from './AaveV4ForkTestBase.sol';
import {AaveV4EquityForkTestBase} from './AaveV4EquityForkTestBase.sol';

contract AaveV4EquityAdapterAgent_BaseForkTest is AaveV4EquityForkTestBase('EquityAdapterUpdate') {
  function _deployAgent() internal override returns (address) {
    return
      address(
        new AaveV4EquityAdapterAgent(
          address(_agentHub),
          address(_rangeValidationModule),
          CONFIGURATOR
        )
      );
  }

  function _postSetup() internal override {
    super._postSetup();
    _grantAdapterRole(_agent);
  }

  function test_adapterAgent_opensAndClosesGate() public {
    uint256 expiresAt = block.timestamp + 3 days;
    assertTrue(_send(_agentId, 'EquityAdapterUpdate', abi.encode(0, 0.001e18, expiresAt, 0)));
    (uint256 step, , uint256 gateExpiresAt) = _adapter.gate();
    assertEq(abi.encode(step, gateExpiresAt), abi.encode(0.001e18, expiresAt));

    IAccessManagerLike accessManager = IAccessManagerLike(AaveV4BaseFork.ACCESS_MANAGER);
    vm.prank(accessManager.getRoleMember(0, 0));
    accessManager.revokeRole(ADAPTER_AGENT_ROLE, _agent);
    assertFalse(_send(_agentId, 'EquityAdapterUpdate', abi.encode(1, 0, 0, 0)));

    vm.warp(expiresAt);
    assertTrue(_send(_agentId, 'EquityAdapterUpdate', abi.encode(1, 0, 0, 0)));
    (, , gateExpiresAt) = _adapter.gate();
    assertEq(gateExpiresAt, 0);
  }
}
