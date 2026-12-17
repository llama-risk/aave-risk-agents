// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {IRiskOracle} from 'chaos-agents/src/contracts/dependencies/IRiskOracle.sol';

import {BaseAaveV4EquityAgent} from './BaseAaveV4EquityAgent.sol';
import {IEquityMultiplierAdapter} from '../../dependencies/adapters/IEquityMultiplierAdapter.sol';

/**
 * @title AaveV4EquityAdapterAgent
 * @author LlamaRisk
 * @notice Opens and closes dividend gates and schedules, starts and releases split holds on the reserve's
 *         EquityMultiplierAdapter. The update value is abi.encode(action, p0, p1, p2):
 *         OPEN_GATE(step, expiresAt), CLOSE_GATE, SCHEDULE_HOLD(at, releaseAfter, k), RELEASE, HOLD.
 *         HOLD starts a hold now, brings a scheduled one forward, or snapshots the held price of one
 *         that started without it. An update is valid only if the adapter's check view for the action
 *         passes, so one that would fail stays pending until it passes or expires.
 */
contract AaveV4EquityAdapterAgent is BaseAaveV4EquityAgent {
  uint256 public constant OPEN_GATE = 0;
  uint256 public constant CLOSE_GATE = 1;
  uint256 public constant SCHEDULE_HOLD = 2;
  uint256 public constant RELEASE = 3;
  uint256 public constant HOLD = 4;

  constructor(
    address agentHub,
    address rangeValidationModule,
    address configurator
  ) BaseAaveV4EquityAgent(agentHub, rangeValidationModule, 'EquityAdapterUpdate', configurator) {}

  function _validateUpdate(
    uint256,
    bytes calldata,
    IRiskOracle.RiskParameterUpdate calldata,
    Market memory market,
    bytes calldata value
  ) internal view override returns (bool) {
    if (value.length != 128) return false;
    (uint256 action, uint256 p0, uint256 p1, uint256 p2) = abi.decode(
      value,
      (uint256, uint256, uint256, uint256)
    );
    (bool ok, , address adapter) = _adapter(market);
    if (!ok) return false;

    if (action == OPEN_GATE) {
      return
        p1 <= type(uint64).max &&
        _passes(
          adapter,
          abi.encodeCall(IEquityMultiplierAdapter.checkOpenGate, (p0, uint64(p1)))
        ) &&
        _canCall(adapter, IEquityMultiplierAdapter.openGate.selector);
    }
    if (action == CLOSE_GATE) {
      return
        _passes(adapter, abi.encodeCall(IEquityMultiplierAdapter.checkCloseGate, ())) &&
        (_gateExpired(adapter) || _canCall(adapter, IEquityMultiplierAdapter.closeGate.selector));
    }
    if (action == SCHEDULE_HOLD) {
      return
        p0 <= type(uint64).max &&
        p1 <= type(uint64).max &&
        _passes(
          adapter,
          abi.encodeCall(IEquityMultiplierAdapter.checkScheduleHold, (uint64(p0), uint64(p1), p2))
        ) &&
        _canCall(adapter, IEquityMultiplierAdapter.scheduleHold.selector);
    }
    if (action == RELEASE) {
      return _passes(adapter, abi.encodeCall(IEquityMultiplierAdapter.checkRelease, ()));
    }
    if (action == HOLD) {
      if (_needsSnapshot(adapter)) {
        return _passes(adapter, abi.encodeCall(IEquityMultiplierAdapter.checkSnapshotHold, ()));
      }
      return
        _passes(adapter, abi.encodeCall(IEquityMultiplierAdapter.checkHold, ())) &&
        _canCall(adapter, IEquityMultiplierAdapter.hold.selector);
    }
    return false;
  }

  function _injectUpdate(
    uint256,
    bytes calldata,
    IRiskOracle.RiskParameterUpdate calldata,
    Market memory market,
    bytes calldata value
  ) internal override {
    (uint256 action, uint256 p0, uint256 p1, uint256 p2) = abi.decode(
      value,
      (uint256, uint256, uint256, uint256)
    );
    (, , address adapter) = _adapter(market);
    IEquityMultiplierAdapter equityAdapter = IEquityMultiplierAdapter(adapter);

    if (action == OPEN_GATE) equityAdapter.openGate(p0, uint64(p1));
    else if (action == CLOSE_GATE) equityAdapter.closeGate();
    else if (action == SCHEDULE_HOLD) equityAdapter.scheduleHold(uint64(p0), uint64(p1), p2);
    else if (action == RELEASE) equityAdapter.release();
    else if (_needsSnapshot(adapter)) equityAdapter.snapshotHold();
    else equityAdapter.hold();
  }

  function _passes(address adapter, bytes memory check) internal view returns (bool ok) {
    (ok, ) = adapter.staticcall(check);
  }

  function _canCall(address adapter, bytes4 selector) internal view returns (bool) {
    return _canCallImmediately(address(this), adapter, selector);
  }

  function _gateExpired(address adapter) internal view returns (bool) {
    (bool ok, uint256[] memory gate) = _staticcallWords(
      adapter,
      abi.encodeCall(IEquityMultiplierAdapter.gate, ()),
      3
    );
    return ok && gate[2] != 0 && block.timestamp >= gate[2];
  }

  /// @dev A hold in force with no held price cached yet
  function _needsSnapshot(address adapter) internal view returns (bool) {
    (bool ok, uint256[] memory hold) = _staticcallWords(
      adapter,
      abi.encodeCall(IEquityMultiplierAdapter.scheduledHold, ()),
      4
    );
    return ok && hold[0] != 0 && block.timestamp >= hold[0] && hold[3] == 0;
  }
}
