// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {AaveV4EquityAdapterAgent} from '../../../src/contracts/agent/v4/AaveV4EquityAdapterAgent.sol';
import {AaveV4EquityPauseAgent} from '../../../src/contracts/agent/v4/AaveV4EquityPauseAgent.sol';
import {AaveV4EquitySuspendAgent} from '../../../src/contracts/agent/v4/AaveV4EquitySuspendAgent.sol';
import {ISpoke} from '../../../src/contracts/dependencies/v4/ISpoke.sol';
import {ISpokeConfigurator} from '../../../src/contracts/dependencies/v4/ISpokeConfigurator.sol';
import {AaveV4EquityForkTestBase} from './AaveV4EquityForkTestBase.sol';

contract AaveV4EquityPauseAgent_BaseForkTest is AaveV4EquityForkTestBase('EquityPauseUpdate') {
  uint256 internal _suspendAgentId;
  uint256 internal _adapterAgentId;

  function _deployAgent() internal override returns (address) {
    return
      address(
        new AaveV4EquityPauseAgent(
          address(_agentHub),
          address(_rangeValidationModule),
          CONFIGURATOR
        )
      );
  }

  function _postSetup() internal override {
    super._postSetup();
    address suspendAgent = address(
      new AaveV4EquitySuspendAgent(
        address(_agentHub),
        address(_rangeValidationModule),
        CONFIGURATOR
      )
    );
    address adapterAgent = address(
      new AaveV4EquityAdapterAgent(
        address(_agentHub),
        address(_rangeValidationModule),
        CONFIGURATOR
      )
    );
    _suspendAgentId = _addAgent(suspendAgent, 'EquitySuspendUpdate');
    _adapterAgentId = _addAgent(adapterAgent, 'EquityAdapterUpdate');

    _grantRole(CONFIGURATOR, ISpokeConfigurator.pauseReserve.selector, _agent);
    _grantRole(CONFIGURATOR, ISpokeConfigurator.updatePaused.selector, _agent);
    _grantSuspendRoles(suspendAgent);
    _grantAdapterRole(adapterAgent);
  }

  function test_splitWindow_pauseThenUnpauseAfterRelease() public {
    uint256 at = block.timestamp + 1 days;
    assertTrue(
      _send(_adapterAgentId, 'EquityAdapterUpdate', abi.encode(2, at, at + 8 hours, 2e18))
    );

    vm.warp(at);
    assertTrue(_send(_suspendAgentId, 'EquitySuspendUpdate', abi.encode(uint256(1))));
    assertTrue(_send(_agentId, 'EquityPauseUpdate', abi.encode(uint256(1))));
    assertTrue(ISpoke(SPOKE).getReserveConfig(_reserveId).paused);
    assertEq(_cf(_latestKey()), 0);
    (, , , uint256 heldShare) = _adapter.scheduledHold();
    assertGt(heldShare, 0);

    assertFalse(_send(_suspendAgentId, 'EquitySuspendUpdate', abi.encode(uint256(0))));
    assertFalse(_send(_agentId, 'EquityPauseUpdate', abi.encode(uint256(0))));

    vm.warp(at + 8 hours);
    assertTrue(_send(_adapterAgentId, 'EquityAdapterUpdate', abi.encode(3, 0, 0, 0)));
    assertFalse(_adapter.holding());

    // the refused updates expired, the workflow asks again
    assertFalse(_checkAndExecute(_agentId));
    assertTrue(_send(_agentId, 'EquityPauseUpdate', abi.encode(uint256(0))));
    assertTrue(_send(_suspendAgentId, 'EquitySuspendUpdate', abi.encode(uint256(0))));
    assertFalse(ISpoke(SPOKE).getReserveConfig(_reserveId).paused);
    assertEq(_cf(_latestKey()), NVDA_CF);
  }
}
