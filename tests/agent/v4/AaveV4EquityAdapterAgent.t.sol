// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {RangeValidationModule} from 'chaos-agents/src/contracts/modules/RangeValidationModule.sol';

import {AaveV4EquityAdapterAgent} from '../../../src/contracts/agent/v4/AaveV4EquityAdapterAgent.sol';
import {IEquityMultiplierAdapter} from '../../../src/contracts/dependencies/adapters/IEquityMultiplierAdapter.sol';
import {AaveV4EquityAgentTestBase} from './AaveV4EquityAgentTestBase.sol';

contract AaveV4EquityAdapterAgent_Test is AaveV4EquityAgentTestBase('EquityAdapterUpdate') {
  AaveV4EquityAdapterAgent internal _adapterAgent;
  uint256 internal constant STEP = 0.001e18;

  function _newAgent() internal override returns (address) {
    _adapterAgent = new AaveV4EquityAdapterAgent(
      address(_agentHub),
      address(new RangeValidationModule()),
      address(_configurator)
    );
    return address(_adapterAgent);
  }

  function _validValue() internal view override returns (bytes memory) {
    return _openGate(STEP, block.timestamp + 3 days);
  }

  function _grantRoles(address agent, bool allowed) internal override {
    bytes4[4] memory selectors = [
      IEquityMultiplierAdapter.openGate.selector,
      IEquityMultiplierAdapter.closeGate.selector,
      IEquityMultiplierAdapter.scheduleHold.selector,
      IEquityMultiplierAdapter.hold.selector
    ];
    for (uint256 i = 0; i < selectors.length; i++) {
      _allow(agent, address(_adapter), selectors[i], allowed);
    }
  }

  function test_validate_rejectsUnknownAction() public view {
    assertFalse(_valid(abi.encode(uint256(5), STEP, block.timestamp + 1 days, 0)));
  }

  function test_openAndCloseGate() public {
    uint256 expiresAt = block.timestamp + 3 days;
    assertTrue(_run(_openGate(STEP, expiresAt)));
    (uint256 step, uint256 openedAt, uint256 gateExpiresAt) = _adapter.gate();
    assertEq(step, STEP);
    assertEq(openedAt, block.timestamp);
    assertEq(gateExpiresAt, expiresAt);
    assertFalse(_valid(_openGate(STEP, expiresAt)));

    assertTrue(_run(_value(1, 0, 0, 0)));
    (, , gateExpiresAt) = _adapter.gate();
    assertEq(gateExpiresAt, 0);
    assertFalse(_valid(_value(1, 0, 0, 0)));

    assertFalse(_valid(_openGate(STEP, block.timestamp + 3 days)));
    vm.warp(openedAt + 20 days);
    assertTrue(_valid(_openGate(STEP, block.timestamp + 3 days)));
  }

  function test_closeGate_afterExpiryWithoutRole() public {
    _run(_openGate(STEP, block.timestamp + 3 days));
    _allow(
      address(_adapterAgent),
      address(_adapter),
      IEquityMultiplierAdapter.closeGate.selector,
      false
    );
    assertFalse(_valid(_value(1, 0, 0, 0)));

    vm.warp(block.timestamp + 3 days);
    assertTrue(_run(_value(1, 0, 0, 0)));
    (, , uint256 expiresAt) = _adapter.gate();
    assertEq(expiresAt, 0);
  }

  function test_openGate_matchesAdapter(
    uint256 step,
    uint256 expiresAt,
    uint256 since,
    bool holdScheduled
  ) public {
    if (holdScheduled) _run(_value(2, block.timestamp + 1 days, block.timestamp + 1 days, 2e18));
    step = bound(step, 0, 2 * _adapter.MAX_STEP());
    expiresAt = bound(expiresAt, block.timestamp - 1 days, block.timestamp + 10 days);
    since = bound(since, 0, 21 days);
    if (since != 0) {
      _run(_openGate(STEP, block.timestamp + 1 days));
      _run(_value(1, 0, 0, 0));
      vm.warp(block.timestamp + since);
      expiresAt += since;
    }
    _assertMatchesAdapter(
      _openGate(step, expiresAt),
      abi.encodeCall(IEquityMultiplierAdapter.openGate, (step, uint64(expiresAt)))
    );
  }

  function test_scheduleHold_matchesAdapter(
    uint256 at,
    uint256 releaseAfter,
    uint256 k,
    bool gateOpen
  ) public {
    if (gateOpen) _run(_openGate(STEP, block.timestamp + 1 days));
    at = bound(at, block.timestamp, block.timestamp + 9 days);
    releaseAfter = bound(releaseAfter, at - 1 hours, at + 5 days);
    k = bound(k, 0, 2);
    _assertMatchesAdapter(
      _value(2, at, releaseAfter, k),
      abi.encodeCall(IEquityMultiplierAdapter.scheduleHold, (uint64(at), uint64(releaseAfter), k))
    );
  }

  function test_scheduleHold() public {
    uint256 at = block.timestamp + 1 days;
    assertFalse(_valid(_value(2, at, uint256(type(uint64).max) + 1, 2e18)));
    assertTrue(_run(_value(2, at, at + 8 hours, 2e18)));
    (uint256 holdAt, uint256 releaseAfter, uint256 k, ) = _adapter.scheduledHold();
    assertEq(abi.encode(holdAt, releaseAfter, k), abi.encode(at, at + 8 hours, 2e18));
    assertFalse(_valid(_value(2, at + 1 days, at + 1 days, 2e18)));
  }

  function test_gateAndHoldNeverOverlap() public {
    uint256 at = block.timestamp + 1 days;
    assertTrue(_run(_openGate(STEP, block.timestamp + 1 days)));
    assertFalse(_valid(_value(2, at, at, 2e18)));
    assertTrue(_run(_value(1, 0, 0, 0)));
    vm.warp(block.timestamp + 21 days);
    at = block.timestamp + 1 days;
    assertTrue(_run(_value(2, at, at, 2e18)));
    assertFalse(_valid(_openGate(STEP, block.timestamp + 1 days)));
  }

  function test_release() public {
    _adapter.setHold(block.timestamp, block.timestamp + 8 hours, 2e18);
    assertFalse(_valid(_value(3, 0, 0, 0)));

    vm.warp(block.timestamp + 8 hours);
    assertTrue(_run(_value(3, 0, 0, 0)));
    (, bool released) = _adapter.holdStatus();
    assertTrue(released);
    assertFalse(_valid(_value(3, 0, 0, 0)));
  }

  function test_release_failureEmitsReleaseFailed() public {
    _adapter.setHold(block.timestamp, block.timestamp, 2e18);
    _adapter.setReleaseReverts(true);
    _publish(_value(3, 0, 0, 0));

    vm.expectEmit(address(_adapterAgent));
    emit AaveV4EquityAdapterAgent.ReleaseFailed(
      address(_adapter),
      abi.encodeWithSignature('Error(string)', 'PriceOutsideBand')
    );
    assertTrue(_checkAndPerformAutomation(_agentId));
    (uint256 at, , , ) = _adapter.scheduledHold();
    assertEq(at, block.timestamp);
  }

  function test_hold_startsHold() public {
    _adapter.setHoldTriggered(true);
    assertTrue(_run(_value(4, 0, 0, 0)));
    (uint256 at, uint256 releaseAfter, uint256 k, uint256 heldShare) = _adapter.scheduledHold();
    assertEq(
      abi.encode(at, releaseAfter, k, heldShare),
      abi.encode(block.timestamp, block.timestamp, 1e18, 180e8)
    );
    assertFalse(_valid(_value(4, 0, 0, 0)));
  }

  function test_hold_needsRole() public {
    _adapter.setHoldTriggered(true);
    _allow(
      address(_adapterAgent),
      address(_adapter),
      IEquityMultiplierAdapter.hold.selector,
      false
    );
    assertFalse(_valid(_value(4, 0, 0, 0)));
    vm.expectRevert();
    _adapter.hold();
  }

  function test_hold_bringsScheduledHoldForward() public {
    _adapter.setHold(block.timestamp + 1 days, block.timestamp + 2 days, 2e18);
    _adapter.setHoldTriggered(true);
    assertTrue(_run(_value(4, 0, 0, 0)));
    (uint256 at, uint256 releaseAfter, uint256 k, ) = _adapter.scheduledHold();
    assertEq(
      abi.encode(at, releaseAfter, k),
      abi.encode(block.timestamp, block.timestamp + 2 days, 2e18)
    );
  }

  function test_hold_snapshotsHoldInForce() public {
    _adapter.setHold(block.timestamp, block.timestamp + 8 hours, 2e18);
    assertTrue(_run(_value(4, 0, 0, 0)));
    (, , , uint256 heldShare) = _adapter.scheduledHold();
    assertEq(heldShare, 180e8);
    assertFalse(_valid(_value(4, 0, 0, 0)));
  }

  function test_hold_failureEmitsHoldFailed() public {
    _publish(_value(4, 0, 0, 0));
    vm.expectEmit(address(_adapterAgent));
    emit AaveV4EquityAdapterAgent.HoldFailed(
      address(_adapter),
      abi.encodeWithSignature('Error(string)', 'HoldNotTriggered')
    );
    assertTrue(_checkAndPerformAutomation(_agentId));
    (uint256 at, , , ) = _adapter.scheduledHold();
    assertEq(at, 0);
  }

  function _assertMatchesAdapter(bytes memory value, bytes memory call) internal {
    bool valid = _valid(value);
    vm.prank(address(_adapterAgent));
    (bool accepted, ) = address(_adapter).call(call);
    assertEq(valid, accepted);
  }

  function _openGate(uint256 step, uint256 expiresAt) internal pure returns (bytes memory) {
    return _value(0, step, expiresAt, 0);
  }

  function _value(
    uint256 action,
    uint256 p0,
    uint256 p1,
    uint256 p2
  ) internal pure returns (bytes memory) {
    return abi.encode(action, p0, p1, p2);
  }
}
