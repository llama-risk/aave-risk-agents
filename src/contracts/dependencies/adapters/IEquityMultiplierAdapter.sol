// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.0;

/// @dev The part of the aave-price-feeds EquityMultiplierAdapter that the equity agents use.
interface IEquityMultiplierAdapter {
  function TOKEN() external view returns (address);

  function gate() external view returns (uint256 step, uint256 openedAt, uint256 expiresAt);

  function scheduledHold()
    external
    view
    returns (uint256 at, uint256 releaseAfter, uint256 k, uint256 heldShare);

  function holding() external view returns (bool);

  function checkOpenGate(uint256 step, uint64 expiresAt) external view;

  function checkCloseGate() external view;

  function checkScheduleHold(uint64 at, uint64 releaseAfter, uint256 k) external view;

  function checkHold() external view;

  function checkSnapshotHold() external view returns (uint256 share);

  function checkRelease() external view returns (uint256 m);

  function openGate(uint256 step, uint64 expiresAt) external;

  function closeGate() external;

  function scheduleHold(uint64 at, uint64 releaseAfter, uint256 k) external;

  function hold() external;

  function release() external;

  function snapshotHold() external;
}
