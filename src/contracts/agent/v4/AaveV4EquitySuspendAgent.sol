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
 *         abi.encode(uint256(1)) to suspend and abi.encode(uint256(0)) to restore. Suspend is valid
 *         while the reserve's latest key has a non-zero collateral factor, and adds a key with
 *         collateral factor 0. Restore is valid while the agent's key is still at 0, even once
 *         governance has added a newer key, and copies the replaced key's current config onto it.
 *         Governance changes made during a suspension go on the replaced key: the Spoke refuses
 *         changes to a key that leave its collateral factor at 0. A suspend that finds the agent's
 *         earlier key still at 0 restores it first, also during a hold. A restore is invalid while
 *         the adapter has a hold scheduled or in force.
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
    (bool read, , ISpoke.DynamicReserveConfig memory config) = _latestDynamicReserveConfig(
      market.spoke,
      reserveId
    );
    if (!read) return false;

    Suspension memory suspension = suspensions[update.market];
    bool suspended = _isSuspended(market.spoke, reserveId, suspension);
    if (suspend == 1) {
      return
        config.collateralFactor != 0 &&
        (!suspended || _canRestore(market.spoke, reserveId, suspension)) &&
        _canCallConfigurator(ISpokeConfigurator.addCollateralFactor.selector) &&
        _configuratorCanCall(market.spoke, ISpoke.addDynamicReserveConfig.selector);
    }
    return suspended && _noHold(adapter) && _canRestore(market.spoke, reserveId, suspension);
  }

  /// @dev The agent's key is still at collateral factor 0, whether or not it is the latest
  function _isSuspended(
    address spoke,
    uint256 reserveId,
    Suspension memory suspension
  ) internal view returns (bool) {
    return suspension.key != 0 && _collateralFactor(spoke, reserveId, suspension.key) == 0;
  }

  function _canRestore(
    address spoke,
    uint256 reserveId,
    Suspension memory suspension
  ) internal view returns (bool) {
    return
      _collateralFactor(spoke, reserveId, suspension.replacedKey) != 0 &&
      _canCallConfigurator(ISpokeConfigurator.updateDynamicReserveConfig.selector) &&
      _configuratorCanCall(spoke, ISpoke.updateDynamicReserveConfig.selector);
  }

  function _collateralFactor(
    address spoke,
    uint256 reserveId,
    uint32 key
  ) internal view returns (uint16) {
    (, ISpoke.DynamicReserveConfig memory config) = _dynamicReserveConfig(spoke, reserveId, key);
    return config.collateralFactor;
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

    Suspension memory suspension = suspensions[update.market];
    delete suspensions[update.market];
    if (_isSuspended(market.spoke, reserveId, suspension)) {
      (, ISpoke.DynamicReserveConfig memory config) = _dynamicReserveConfig(
        market.spoke,
        reserveId,
        suspension.replacedKey
      );
      ISpokeConfigurator(CONFIGURATOR).updateDynamicReserveConfig(
        market.spoke,
        reserveId,
        suspension.key,
        config
      );
    }

    if (uint256(bytes32(value)) == 1) {
      (, uint32 replacedKey, ) = _latestDynamicReserveConfig(market.spoke, reserveId);
      uint32 key = ISpokeConfigurator(CONFIGURATOR).addCollateralFactor(market.spoke, reserveId, 0);
      suspensions[update.market] = Suspension(key, replacedKey);
    }
  }
}
