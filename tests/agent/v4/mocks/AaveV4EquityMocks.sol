// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {IAccessManager} from '../../../../src/contracts/dependencies/v4/IAccessManager.sol';

/// @dev Follows the EquityMultiplierAdapter's gate and hold rules. Release and hold triggers are set by the test
contract EquityAdapterMock {
  struct Gate {
    uint256 step;
    uint256 openedAt;
    uint256 expiresAt;
  }

  struct Hold {
    uint256 at;
    uint256 releaseAfter;
    uint256 k;
    uint256 heldShare;
  }

  uint256 public constant MAX_STEP = 0.005e18;
  uint256 public constant MIN_GATE_GAP = 20 days;
  uint256 public constant MAX_GATE_DURATION = 7 days;
  uint256 public constant MAX_RELEASE_DELAY = 4 days;
  uint256 public constant MIN_HOLD_NOTICE = 24 hours;
  uint256 public constant MAX_HOLD_LEAD = 3 days;

  address public immutable authority;
  address public immutable TOKEN;
  int256 public latestAnswer = 180e8;

  Gate public gate;
  Hold public scheduledHold;
  bool public releaseReverts;
  bool public holdTriggered;

  constructor(address authority_, address token) {
    authority = authority_;
    TOKEN = token;
  }

  modifier restricted() {
    _checkCanCall();
    _;
  }

  function decimals() external pure returns (uint8) {
    return 8;
  }

  function holding() public view returns (bool) {
    return scheduledHold.at != 0 && block.timestamp >= scheduledHold.at;
  }

  function checkOpenGate(uint256 step, uint64 expiresAt) public view {
    require(gate.expiresAt == 0, 'GateAlreadyOpen');
    require(!holding(), 'HoldInForce');
    require(
      step != 0 &&
        step <= MAX_STEP &&
        expiresAt > block.timestamp &&
        expiresAt <= block.timestamp + MAX_GATE_DURATION,
      'InvalidGate'
    );
    require(gate.openedAt == 0 || block.timestamp >= gate.openedAt + MIN_GATE_GAP, 'GateTooSoon');
  }

  function openGate(uint256 step, uint64 expiresAt) external restricted {
    checkOpenGate(step, expiresAt);
    gate = Gate(step, block.timestamp, expiresAt);
  }

  function checkCloseGate() public view {
    require(gate.expiresAt != 0, 'NoGate');
    require(!holding(), 'HoldInForce');
  }

  function closeGate() external {
    checkCloseGate();
    if (block.timestamp < gate.expiresAt) _checkCanCall();
    gate.step = 0;
    gate.expiresAt = 0;
  }

  function checkScheduleHold(uint64 at, uint64 releaseAfter, uint256 k) public view {
    require(scheduledHold.at == 0, 'HoldAlreadyScheduled');
    require(
      k != 0 &&
        releaseAfter >= at &&
        releaseAfter <= at + MAX_RELEASE_DELAY &&
        at >= block.timestamp + MIN_HOLD_NOTICE &&
        at <= block.timestamp + MAX_HOLD_LEAD,
      'InvalidHold'
    );
  }

  function scheduleHold(uint64 at, uint64 releaseAfter, uint256 k) external restricted {
    checkScheduleHold(at, releaseAfter, k);
    scheduledHold = Hold(at, releaseAfter, k, 0);
  }

  function checkSnapshotHold() public view returns (uint256) {
    require(scheduledHold.at != 0, 'NoHold');
    require(block.timestamp >= scheduledHold.at, 'TooEarly');
    require(scheduledHold.heldShare == 0, 'AlreadySnapshotted');
    return uint256(latestAnswer);
  }

  function snapshotHold() external {
    scheduledHold.heldShare = checkSnapshotHold();
  }

  function checkHold() public view {
    require(!holding(), 'HoldAlreadyScheduled');
    require(holdTriggered, 'HoldNotTriggered');
  }

  function hold() external restricted {
    checkHold();
    Hold memory h = scheduledHold;
    if (h.at == 0) h = Hold(0, block.timestamp, 1e18, 0);
    scheduledHold = Hold(block.timestamp, h.releaseAfter, h.k, uint256(latestAnswer));
  }

  function setHoldTriggered(bool triggered) external {
    holdTriggered = triggered;
  }

  function checkRelease() public view returns (uint256) {
    require(scheduledHold.at != 0, 'NoHold');
    require(block.timestamp >= scheduledHold.releaseAfter, 'TooEarly');
    require(!releaseReverts, 'PriceOutsideBand');
    return scheduledHold.k;
  }

  function release() external {
    checkRelease();
    delete scheduledHold;
    gate.step = 0;
    gate.expiresAt = 0;
  }

  function cancelHold() external {
    delete scheduledHold;
  }

  function setHold(uint256 at, uint256 releaseAfter, uint256 k) public {
    scheduledHold = Hold(at, releaseAfter, k, 0);
  }

  function setReleaseReverts(bool reverts) external {
    releaseReverts = reverts;
  }

  function _checkCanCall() internal view {
    (bool immediate, ) = IAccessManager(authority).canCall(msg.sender, address(this), msg.sig);
    require(immediate, 'AccessManagedUnauthorized');
  }
}
