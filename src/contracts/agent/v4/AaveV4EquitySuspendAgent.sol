// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {IRiskOracle} from 'chaos-agents/src/contracts/dependencies/IRiskOracle.sol';

import {BaseAaveV4EquityAgent} from './BaseAaveV4EquityAgent.sol';
import {ISpoke} from '../../dependencies/v4/ISpoke.sol';
import {ISpokeConfigurator} from '../../dependencies/v4/ISpokeConfigurator.sol';

/**
 * @title AaveV4EquitySuspendAgent
 * @author LlamaRisk
 * @notice Stops new borrowing against a tokenized equity and restores it. The update value is
 *         abi.encode(uint256(1)) to suspend and abi.encode(uint256(0)) to restore. Suspend adds a
 *         dynamic config key with collateral factor 0. Restore writes the collateral factor of the
 *         replaced key back onto the agent's own key, and is invalid while the adapter is holding.
 */
contract AaveV4EquitySuspendAgent is BaseAaveV4EquityAgent {
  struct Suspension {
    uint32 key;
    uint16 collateralFactor; // of the replaced key, non-zero while suspended
  }

  mapping(address market => Suspension) public suspensions;

  constructor(
    address agentHub,
    address rangeValidationModule,
    address configurator
  ) BaseAaveV4EquityAgent(agentHub, rangeValidationModule, 'EquitySuspendUpdate', configurator) {}

  function _validateUpdate(
    uint256,
    bytes calldata,
    IRiskOracle.RiskParameterUpdate calldata update,
    Market memory market,
    bytes calldata value
  ) internal view override returns (bool) {
    (bool ok, uint256 suspend) = _decodeUint(value, 1);
    if (!ok) return false;
    (bool listed, uint256 reserveId, address adapter) = _adapter(market);
    if (!listed) return false;
    bool suspended = suspensions[update.market].collateralFactor != 0;

    if (suspend == 1) {
      (bool read, , ISpoke.DynamicReserveConfig memory config) = _latestDynamicReserveConfig(
        market.spoke,
        reserveId
      );
      return
        !suspended &&
        read &&
        config.collateralFactor != 0 &&
        _canCallConfigurator(ISpokeConfigurator.addCollateralFactor.selector) &&
        _configuratorCanCall(market.spoke, ISpoke.addDynamicReserveConfig.selector);
    }

    (bool readStatus, bool holding, ) = _holdStatus(adapter);
    return
      suspended &&
      readStatus &&
      !holding &&
      _canCallConfigurator(ISpokeConfigurator.updateCollateralFactor.selector) &&
      _configuratorCanCall(market.spoke, ISpoke.updateDynamicReserveConfig.selector);
  }

  function _injectUpdate(
    uint256,
    bytes calldata,
    IRiskOracle.RiskParameterUpdate calldata update,
    Market memory market,
    bytes calldata value
  ) internal override {
    (, uint256 reserveId, ) = _adapter(market);

    if (uint256(bytes32(value)) == 1) {
      (, , ISpoke.DynamicReserveConfig memory config) = _latestDynamicReserveConfig(
        market.spoke,
        reserveId
      );
      uint32 key = ISpokeConfigurator(CONFIGURATOR).addCollateralFactor(market.spoke, reserveId, 0);
      suspensions[update.market] = Suspension(key, config.collateralFactor);
      return;
    }

    Suspension memory suspension = suspensions[update.market];
    delete suspensions[update.market];
    // governance may already have set a collateral factor on our key
    (, ISpoke.DynamicReserveConfig memory current) = _dynamicReserveConfig(
      market.spoke,
      reserveId,
      suspension.key
    );
    if (current.collateralFactor == 0) {
      ISpokeConfigurator(CONFIGURATOR).updateCollateralFactor(
        market.spoke,
        reserveId,
        suspension.key,
        suspension.collateralFactor
      );
    }
  }
}
