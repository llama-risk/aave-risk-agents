// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {IRiskOracle} from 'chaos-agents/src/contracts/dependencies/IRiskOracle.sol';

import {BaseAaveV4EquityAgent} from './BaseAaveV4EquityAgent.sol';
import {IEquityMultiplierAdapter} from '../../dependencies/adapters/IEquityMultiplierAdapter.sol';
import {ISpoke} from '../../dependencies/v4/ISpoke.sol';
import {ISpokeConfigurator} from '../../dependencies/v4/ISpokeConfigurator.sol';

/**
 * @title AaveV4EquitySuspendAgent
 * @author LlamaRisk
 * @notice Stops new borrowing against a tokenized equity and restores it. The update value is
 *         abi.encode(uint256(1)) to suspend and abi.encode(uint256(0)) to restore. Both read the
 *         reserve's latest key, not the agent's record. Suspend is valid while the latest key has a
 *         non-zero collateral factor, and adds a key with collateral factor 0. Restore is valid while
 *         that key is still the latest at 0, and writes the replaced key's current collateral factor
 *         onto it. It is invalid while the adapter has a hold scheduled or in force.
 */
contract AaveV4EquitySuspendAgent is BaseAaveV4EquityAgent {
  struct Suspension {
    uint32 key; // the agent's collateral factor 0 key
    uint32 replacedKey;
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
    (
      bool read,
      uint32 key,
      ISpoke.DynamicReserveConfig memory config
    ) = _latestDynamicReserveConfig(market.spoke, reserveId);
    if (!read) return false;

    if (suspend == 1) {
      return
        config.collateralFactor != 0 &&
        _canCallConfigurator(ISpokeConfigurator.addCollateralFactor.selector) &&
        _configuratorCanCall(market.spoke, ISpoke.addDynamicReserveConfig.selector);
    }

    Suspension memory suspension = suspensions[update.market];
    return
      suspension.key != 0 &&
      suspension.key == key &&
      config.collateralFactor == 0 &&
      _replacedCf(market.spoke, reserveId, suspension.replacedKey) != 0 &&
      _noHold(adapter) &&
      _canCallConfigurator(ISpokeConfigurator.updateCollateralFactor.selector) &&
      _configuratorCanCall(market.spoke, ISpoke.updateDynamicReserveConfig.selector);
  }

  function _replacedCf(
    address spoke,
    uint256 reserveId,
    uint32 key
  ) internal view returns (uint16) {
    (, ISpoke.DynamicReserveConfig memory replaced) = _dynamicReserveConfig(spoke, reserveId, key);
    return replaced.collateralFactor;
  }

  /// @dev No hold scheduled or in force
  function _noHold(address adapter) internal view returns (bool) {
    (bool ok, uint256[] memory hold) = _staticcallWords(
      adapter,
      abi.encodeCall(IEquityMultiplierAdapter.scheduledHold, ()),
      4
    );
    return ok && hold[0] == 0;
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
      (, uint32 replacedKey, ) = _latestDynamicReserveConfig(market.spoke, reserveId);
      uint32 key = ISpokeConfigurator(CONFIGURATOR).addCollateralFactor(market.spoke, reserveId, 0);
      suspensions[update.market] = Suspension(key, replacedKey);
      return;
    }

    Suspension memory suspension = suspensions[update.market];
    delete suspensions[update.market];
    ISpokeConfigurator(CONFIGURATOR).updateCollateralFactor(
      market.spoke,
      reserveId,
      suspension.key,
      _replacedCf(market.spoke, reserveId, suspension.replacedKey)
    );
  }
}
