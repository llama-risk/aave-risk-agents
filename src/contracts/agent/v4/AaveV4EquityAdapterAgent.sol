// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {IRiskOracle} from 'chaos-agents/src/contracts/dependencies/IRiskOracle.sol';

import {BaseAaveV4EquityAgent} from './BaseAaveV4EquityAgent.sol';
import {IEquityMultiplierAdapter} from '../../dependencies/adapters/IEquityMultiplierAdapter.sol';

/**
 * @title AaveV4EquityAdapterAgent
 * @author LlamaRisk
 * @notice Opens and closes dividend gates and schedules and releases split holds on the reserve's
 *         EquityMultiplierAdapter. The update value is abi.encode(action, p0, p1, p2):
 *         OPEN_GATE(step, expiresAt), CLOSE_GATE, SCHEDULE_HOLD(at, releaseAfter, k), RELEASE.
 *         Validation mirrors the adapter's own checks. A failed release emits ReleaseFailed.
 */
contract AaveV4EquityAdapterAgent is BaseAaveV4EquityAgent {
  uint256 public constant OPEN_GATE = 0;
  uint256 public constant CLOSE_GATE = 1;
  uint256 public constant SCHEDULE_HOLD = 2;
  uint256 public constant RELEASE = 3;

  event ReleaseFailed(address indexed adapter, bytes reason);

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

    if (action == OPEN_GATE) return _canOpenGate(adapter, p0, p1);
    if (action == CLOSE_GATE) return _canCloseGate(adapter);
    if (action == SCHEDULE_HOLD) return _canScheduleHold(adapter, p0, p1, p2);
    if (action == RELEASE) return _canRelease(adapter);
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

    if (action == OPEN_GATE) {
      equityAdapter.openGate(p0, uint64(p1));
    } else if (action == CLOSE_GATE) {
      equityAdapter.closeGate();
    } else if (action == SCHEDULE_HOLD) {
      equityAdapter.scheduleHold(uint64(p0), uint64(p1), p2);
    } else {
      // the adapter's issuer and price band checks decide whether the hold can end
      try equityAdapter.release() {} catch (bytes memory reason) {
        emit ReleaseFailed(adapter, reason);
      }
    }
  }

  function _canOpenGate(
    address adapter,
    uint256 step,
    uint256 expiresAt
  ) internal view returns (bool) {
    (bool ok, uint256[] memory gate) = _gate(adapter);
    (bool okStep, uint256 maxStep) = _read(adapter, IEquityMultiplierAdapter.MAX_STEP.selector);
    (bool okDuration, uint256 maxDuration) = _read(
      adapter,
      IEquityMultiplierAdapter.MAX_GATE_DURATION.selector
    );
    (bool okGap, uint256 gap) = _read(adapter, IEquityMultiplierAdapter.MIN_GATE_GAP.selector);
    return
      ok &&
      okStep &&
      okDuration &&
      okGap &&
      gate[2] == 0 &&
      step != 0 &&
      step <= maxStep &&
      expiresAt > block.timestamp &&
      expiresAt - block.timestamp <= maxDuration &&
      (gate[1] == 0 || block.timestamp >= gate[1] + gap) &&
      _canCallImmediately(address(this), adapter, IEquityMultiplierAdapter.openGate.selector);
  }

  function _canCloseGate(address adapter) internal view returns (bool) {
    (bool ok, uint256[] memory gate) = _gate(adapter);
    return
      ok &&
      gate[2] != 0 &&
      (block.timestamp >= gate[2] ||
        _canCallImmediately(address(this), adapter, IEquityMultiplierAdapter.closeGate.selector));
  }

  function _canScheduleHold(
    address adapter,
    uint256 at,
    uint256 releaseAfter,
    uint256 k
  ) internal view returns (bool) {
    (bool ok, uint256[] memory hold) = _hold(adapter);
    (bool okNotice, uint256 notice) = _read(
      adapter,
      IEquityMultiplierAdapter.MIN_HOLD_NOTICE.selector
    );
    (bool okDuration, uint256 maxDuration) = _read(
      adapter,
      IEquityMultiplierAdapter.MAX_HOLD_DURATION.selector
    );
    return
      ok &&
      okNotice &&
      okDuration &&
      hold[0] == 0 &&
      k != 0 &&
      releaseAfter <= type(uint64).max &&
      at >= block.timestamp + notice &&
      releaseAfter >= at &&
      releaseAfter - at <= maxDuration &&
      _canCallImmediately(address(this), adapter, IEquityMultiplierAdapter.scheduleHold.selector);
  }

  function _canRelease(address adapter) internal view returns (bool) {
    (bool ok, uint256[] memory hold) = _hold(adapter);
    return ok && hold[0] != 0 && block.timestamp >= hold[1];
  }

  function _gate(address adapter) internal view returns (bool, uint256[] memory) {
    return _staticcallWords(adapter, abi.encodeCall(IEquityMultiplierAdapter.gate, ()), 3);
  }

  function _hold(address adapter) internal view returns (bool, uint256[] memory) {
    return _staticcallWords(adapter, abi.encodeCall(IEquityMultiplierAdapter.scheduledHold, ()), 4);
  }

  function _read(address adapter, bytes4 selector) internal view returns (bool, uint256) {
    return _staticcallWord(adapter, abi.encodeWithSelector(selector));
  }
}
