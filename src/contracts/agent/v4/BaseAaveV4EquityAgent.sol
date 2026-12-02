// SPDX-License-Identifier: BUSL-1.1
pragma solidity ^0.8.27;

import {BaseAaveV4Agent} from './BaseAaveV4Agent.sol';
import {IEquityMultiplierAdapter} from '../../dependencies/adapters/IEquityMultiplierAdapter.sol';

/**
 * @title BaseAaveV4EquityAgent
 * @author LlamaRisk
 * @notice Base for the tokenized equity agents. An update is valid only for a spoke reserve whose
 *         live price source is an EquityMultiplierAdapter of the reserve's asset. Agents check the
 *         permission of each action in _validateUpdate.
 */
abstract contract BaseAaveV4EquityAgent is BaseAaveV4Agent {
  constructor(
    address agentHub,
    address rangeValidationModule,
    string memory updateType,
    address configurator
  ) BaseAaveV4Agent(agentHub, rangeValidationModule, updateType, '', configurator) {}

  function _configuratorSelector() internal pure override returns (bytes4) {
    return bytes4(0);
  }

  function _canCallConfigurator(bytes4 selector) internal view override returns (bool) {
    return selector == bytes4(0) || super._canCallConfigurator(selector);
  }

  function _adapter(
    Market memory market
  ) internal view returns (bool, uint256 reserveId, address adapter) {
    bool ok;
    (ok, , reserveId) = _reserveId(market.hub, market.spoke, market.asset);
    if (!ok) return (false, 0, address(0));
    adapter = _reserveSource(market.spoke, reserveId);
    uint256 token;
    (ok, token) = _staticcallWord(adapter, abi.encodeCall(IEquityMultiplierAdapter.TOKEN, ()));
    if (!ok || token != uint160(market.asset)) return (false, 0, address(0));
    return (true, reserveId, adapter);
  }

  function _holdStatus(address adapter) internal view returns (bool, bool holding, bool released) {
    (bool ok, uint256[] memory words) = _staticcallWords(
      adapter,
      abi.encodeCall(IEquityMultiplierAdapter.holdStatus, ()),
      2
    );
    if (!ok || words[0] > 1 || words[1] > 1) return (false, false, false);
    return (true, words[0] == 1, words[1] == 1);
  }
}
