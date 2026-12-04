// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

/// @dev The part of the aave-price-feeds EquityMultiplierAdapter that the equity agents use.
interface IEquityMultiplierAdapter {
  function MAX_STEP() external view returns (uint256);

  function MIN_GATE_GAP() external view returns (uint256);

  function MAX_GATE_DURATION() external view returns (uint256);

  function MAX_HOLD_DURATION() external view returns (uint256);

  function MIN_HOLD_NOTICE() external view returns (uint256);

  function MAX_HOLD_NOTICE() external view returns (uint256);

  function TOKEN() external view returns (address);

  function gate() external view returns (uint256 step, uint256 openedAt, uint256 expiresAt);

  function scheduledHold()
    external
    view
    returns (uint256 at, uint256 releaseAfter, uint256 k, uint256 heldShare);

  function holdStatus() external view returns (bool holding, bool released);

  function openGate(uint256 step, uint64 expiresAt) external;

  function closeGate() external;

  function scheduleHold(uint64 at, uint64 releaseAfter, uint256 k) external;

  function hold() external;

  function release() external;

  function snapshotHold() external;
}
