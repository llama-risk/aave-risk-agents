// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {IRiskOracle} from 'chaos-agents/src/contracts/dependencies/IRiskOracle.sol';

import {BaseAaveV4EquityAgent} from './BaseAaveV4EquityAgent.sol';
import {IEquityMultiplierAdapter} from '../../dependencies/adapters/IEquityMultiplierAdapter.sol';
import {ISpoke} from '../../dependencies/v4/ISpoke.sol';
import {ISpokeConfigurator} from '../../dependencies/v4/ISpokeConfigurator.sol';

/**
 * @title AaveV4EquityPauseAgent
 * @author LlamaRisk
 * @notice Pauses a tokenized equity reserve for a split hold and unpauses it after the release.
 *         The update value is abi.encode(uint256(1)) to pause and abi.encode(uint256(0)) to
 *         unpause. Pause is valid only while the adapter is holding and also snapshots the held
 *         price. Unpause is valid only for the agent's own pause, once the hold was released.
 */
contract AaveV4EquityPauseAgent is BaseAaveV4EquityAgent {
  mapping(address market => bool) public pausedByAgent;

  constructor(
    address agentHub,
    address rangeValidationModule,
    address configurator
  ) BaseAaveV4EquityAgent(agentHub, rangeValidationModule, 'EquityPauseUpdate', configurator) {}

  error ReserveStillPaused();

  /// @notice Forgets the agent's pause once the reserve is unpaused, so the agent never lifts a
  ///         later pause it did not set. Anyone can call it
  function sync(address hub, address spoke, address asset) external {
    (bool ok, , uint256 reserveId) = _reserveId(hub, spoke, asset);
    ISpoke.ReserveConfig memory config;
    if (ok) (ok, config) = _reserveConfig(spoke, reserveId);
    if (!ok || config.paused) revert ReserveStillPaused();
    delete pausedByAgent[marketId(hub, spoke, asset)];
  }

  function _validateUpdate(
    uint256,
    bytes calldata,
    IRiskOracle.RiskParameterUpdate calldata update,
    Market memory market,
    bytes calldata value
  ) internal view override returns (bool) {
    (bool ok, uint256 pause) = _decodeUint(value, 1);
    if (!ok) return false;
    uint256 reserveId;
    address adapter;
    (ok, reserveId, adapter) = _adapter(market);
    if (!ok || !_configuratorCanCall(market.spoke, ISpoke.updateReserveConfig.selector)) {
      return false;
    }
    bool holding;
    bool released;
    (ok, holding, released) = _holdStatus(adapter);
    if (!ok) return false;
    ISpoke.ReserveConfig memory config;
    (ok, config) = _reserveConfig(market.spoke, reserveId);
    if (!ok) return false;

    if (pause == 1) {
      return
        holding && !config.paused && _canCallConfigurator(ISpokeConfigurator.pauseReserve.selector);
    }
    return
      pausedByAgent[update.market] &&
      config.paused &&
      !holding &&
      released &&
      _canCallConfigurator(ISpokeConfigurator.updatePaused.selector);
  }

  function _injectUpdate(
    uint256,
    bytes calldata,
    IRiskOracle.RiskParameterUpdate calldata update,
    Market memory market,
    bytes calldata value
  ) internal override {
    (, uint256 reserveId, address adapter) = _adapter(market);

    if (uint256(bytes32(value)) == 1) {
      ISpokeConfigurator(CONFIGURATOR).pauseReserve(market.spoke, reserveId);
      pausedByAgent[update.market] = true;
      // caches the held price at the hold start, a no-op if already cached
      try IEquityMultiplierAdapter(adapter).snapshotHold() {} catch {}
    } else {
      ISpokeConfigurator(CONFIGURATOR).updatePaused(market.spoke, reserveId, false);
      delete pausedByAgent[update.market];
    }
  }
}
