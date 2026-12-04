// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {IAccessManager} from '../../../../src/contracts/dependencies/v4/IAccessManager.sol';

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
  uint256 public constant MAX_HOLD_DURATION = 4 days;
  uint256 public constant MIN_HOLD_NOTICE = 24 hours;
  uint256 public constant MAX_HOLD_NOTICE = 7 days;

  address public immutable authority;
  address public immutable TOKEN;
  int256 public latestAnswer = 180e8;

  Gate public gate;
  Hold public scheduledHold;
  bool public releaseReverts;
  bool public holdTriggered;
  bool internal _released;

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

  function holdStatus() external view returns (bool holding, bool released) {
    Hold memory h = scheduledHold;
    holding = h.at != 0 && block.timestamp >= h.at;
    return (holding, _released);
  }

  function openGate(uint256 step, uint64 expiresAt) external restricted {
    require(gate.expiresAt == 0, 'GateAlreadyOpen');
    require(scheduledHold.at == 0, 'HoldAlreadyScheduled');
    require(
      step != 0 &&
        step <= MAX_STEP &&
        expiresAt > block.timestamp &&
        expiresAt <= block.timestamp + MAX_GATE_DURATION,
      'InvalidGate'
    );
    require(gate.openedAt == 0 || block.timestamp >= gate.openedAt + MIN_GATE_GAP, 'GateTooSoon');
    gate = Gate(step, block.timestamp, expiresAt);
  }

  function closeGate() external {
    require(gate.expiresAt != 0, 'NoGate');
    if (block.timestamp < gate.expiresAt) _checkCanCall();
    gate.step = 0;
    gate.expiresAt = 0;
  }

  function scheduleHold(uint64 at, uint64 releaseAfter, uint256 k) external restricted {
    require(scheduledHold.at == 0, 'HoldAlreadyScheduled');
    require(gate.expiresAt == 0, 'GateAlreadyOpen');
    require(
      k != 0 &&
        releaseAfter >= at &&
        releaseAfter <= at + MAX_HOLD_DURATION &&
        at >= block.timestamp + MIN_HOLD_NOTICE &&
        at <= block.timestamp + MAX_HOLD_NOTICE,
      'InvalidHold'
    );
    scheduledHold = Hold(at, releaseAfter, k, 0);
  }

  function snapshotHold() external {
    require(scheduledHold.at != 0, 'NoHold');
    require(block.timestamp >= scheduledHold.at, 'TooEarly');
    require(scheduledHold.heldShare == 0, 'AlreadySnapshotted');
    scheduledHold.heldShare = uint256(latestAnswer);
  }

  function hold() external {
    Hold memory h = scheduledHold;
    require(h.at == 0 || block.timestamp < h.at, 'HoldAlreadyScheduled');
    require(holdTriggered, 'HoldNotTriggered');
    if (h.at == 0) h = Hold(0, block.timestamp, 1e18, 0);
    scheduledHold = Hold(block.timestamp, h.releaseAfter, h.k, uint256(latestAnswer));
  }

  function setHoldTriggered(bool triggered) external {
    holdTriggered = triggered;
  }

  function release() external {
    require(scheduledHold.at != 0, 'NoHold');
    require(block.timestamp >= scheduledHold.releaseAfter, 'TooEarly');
    require(!releaseReverts, 'PriceOutsideBand');
    delete scheduledHold;
    _released = true;
  }

  function setHold(uint256 at, uint256 releaseAfter, uint256 k) public {
    scheduledHold = Hold(at, releaseAfter, k, 0);
    _released = false;
  }

  function setReleaseReverts(bool reverts) external {
    releaseReverts = reverts;
  }

  function _checkCanCall() internal view {
    (bool immediate, ) = IAccessManager(authority).canCall(msg.sender, address(this), msg.sig);
    require(immediate, 'AccessManagedUnauthorized');
  }
}
