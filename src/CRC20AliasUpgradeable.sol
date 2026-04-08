// SPDX-License-Identifier: MIT
pragma solidity ^1.1.2;

import "openzeppelin-contracts-upgradeable/token/CRC20/CRC20Upgradeable.sol";
import {Initializable} from "openzeppelin-contracts-upgradeable/proxy/utils/Initializable.sol";

abstract contract CRC20AliasUpgradeable is Initializable, CRC20Upgradeable {
    bytes32 private constant _NATIVE_UNIT_HASH = keccak256("units");

    event TransferUnit(
        address indexed from,
        address indexed to,
        uint256 unitAmount,
        string unit,
        uint256 nativeAmount
    );

    event ApprovalUnit(
        address indexed owner,
        address indexed spender,
        uint256 unitAmount,
        string unit,
        uint256 nativeAmount
    );

    function __CRC20Alias_init(string memory name_, string memory symbol_) internal onlyInitializing {
        __CRC20_init(name_, symbol_);
        __CRC20Alias_init_unchained();
    }

    function __CRC20Alias_init_unchained() internal onlyInitializing {}

    function supportsUnit(string memory unit) public view virtual returns (bool) {
        return _isNativeUnit(unit) || _supportsAdditionalUnit(unit);
    }

    function supportedUnits() public view virtual returns (string[] memory units) {
        string[] memory additionalUnits = _additionalUnits();
        units = new string[](additionalUnits.length + 1);
        units[0] = "units";

        for (uint256 i = 0; i < additionalUnits.length; ++i) {
            units[i + 1] = additionalUnits[i];
        }
    }

    function preferredUnit() public view virtual returns (string memory unit) {
        return _preferredUnit();
    }

    function amountForUnits(uint256 units, string memory unit) public view virtual returns (uint256 amount) {
        if (_isNativeUnit(unit)) {
            return units;
        }

        _requireSupportedUnit(unit);
        return _amountForUnits(units, unit);
    }

    function unitsForAmount(uint256 amount, string memory unit) public view virtual returns (uint256 units) {
        if (_isNativeUnit(unit)) {
            return amount;
        }

        _requireSupportedUnit(unit);
        return _unitsForAmount(amount, unit);
    }

    function balanceOfUnit(address account, string memory unit) public view virtual returns (uint256 amount) {
        return amountForUnits(balanceOf(account), unit);
    }

    function totalSupplyUnit(string memory unit) public view virtual returns (uint256 amount) {
        return amountForUnits(totalSupply(), unit);
    }

    function allowanceUnit(address owner, address spender, string memory unit) public view virtual returns (uint256 amount) {
        return amountForUnits(allowance(owner, spender), unit);
    }

    function transferUnit(address to, uint256 amount, string memory unit) public virtual returns (bool) {
        uint256 nativeAmount = unitsForAmount(amount, unit);
        bool success = transfer(to, nativeAmount);

        emit TransferUnit(_msgSender(), to, amount, unit, nativeAmount);

        return success;
    }

    function transferFromUnit(address from, address to, uint256 amount, string memory unit) public virtual returns (bool) {
        uint256 nativeAmount = unitsForAmount(amount, unit);
        bool success = transferFrom(from, to, nativeAmount);

        emit TransferUnit(from, to, amount, unit, nativeAmount);

        return success;
    }

    function approveUnit(address spender, uint256 amount, string memory unit) public virtual returns (bool) {
        uint256 nativeAmount = unitsForAmount(amount, unit);
        bool success = approve(spender, nativeAmount);

        emit ApprovalUnit(_msgSender(), spender, amount, unit, nativeAmount);

        return success;
    }

    function _mintUnit(address to, uint256 amount, string memory unit) internal virtual returns (uint256 nativeAmount) {
        nativeAmount = unitsForAmount(amount, unit);
        _mint(to, nativeAmount);
    }

    function _burnUnit(address from, uint256 amount, string memory unit) internal virtual returns (uint256 nativeAmount) {
        nativeAmount = unitsForAmount(amount, unit);
        _burn(from, nativeAmount);
    }

    function _requireSupportedUnit(string memory unit) internal view virtual {
        require(supportsUnit(unit), "CRC20Alias: unsupported unit");
    }

    function _isNativeUnit(string memory unit) internal pure returns (bool) {
        return keccak256(bytes(unit)) == _NATIVE_UNIT_HASH;
    }

    function _additionalUnits() internal view virtual returns (string[] memory units);

    function _preferredUnit() internal view virtual returns (string memory unit);

    function _supportsAdditionalUnit(string memory unit) internal view virtual returns (bool);

    function _unitsForAmount(uint256 amount, string memory unit) internal view virtual returns (uint256 units);

    function _amountForUnits(uint256 units, string memory unit) internal view virtual returns (uint256 amount);

    uint256[50] private __gap;
}
