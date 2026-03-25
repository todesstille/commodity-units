// SPDX-License-Identifier: MIT
pragma solidity ^1.1.2;

import "openzeppelin-contracts/token/CRC20/extensions/CRC20Permit.sol";
import "openzeppelin-contracts/utils/cryptography/EDDSA.sol";

abstract contract CRC20Alias is CRC20Permit {
    bytes32 private constant _PERMIT_UNIT_TYPEHASH =
        keccak256("PermitUnit(address owner,address spender,uint256 amount,string unit,uint256 nonce,uint256 deadline)");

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

    constructor(string memory name_, string memory symbol_) CRC20(name_, symbol_) CRC20Permit(name_) {}

    function supportsUnit(string memory unit) public view virtual returns (bool) {
        return _isUnits(unit);
    }

    function amountForUnits(uint256 units, string memory unit) public view virtual returns (uint256 amount) {
        if (_isUnits(unit)) {
            return units;
        }

        _requireSupportedUnit(unit);
        return _amountForUnits(units, unit);
    }

    function unitsForAmount(uint256 amount, string memory unit) public view virtual returns (uint256 units) {
        if (_isUnits(unit)) {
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

    function permitUnit(
        address owner,
        address spender,
        uint256 amount,
        string memory unit,
        uint256 deadline,
        bytes memory signature
    ) public virtual {
        if (_isUnits(unit)) {
            permit(owner, spender, amount, deadline, signature);
            emit ApprovalUnit(owner, spender, amount, unit, amount);
            return;
        }

        require(block.timestamp <= deadline, "CRC20Alias: expired deadline");
        _requireSupportedUnit(unit);

        bytes32 unitHash = keccak256(bytes(unit));
        bytes32 structHash =
            keccak256(abi.encode(_PERMIT_UNIT_TYPEHASH, owner, spender, amount, unitHash, _useNonce(owner), deadline));
        bytes32 hash = _hashTypedDataV4(structHash);

        (address signer, EDDSA.RecoverError error) = EDDSA.tryRecover(hash, signature);
        require(error == EDDSA.RecoverError.NoError && signer == owner, "CRC20Alias: invalid signature");

        uint256 nativeAmount = _unitsForAmount(amount, unit);
        _approve(owner, spender, nativeAmount);
        emit ApprovalUnit(owner, spender, amount, unit, nativeAmount);
    }

    function _requireSupportedUnit(string memory unit) internal view virtual {
        require(supportsUnit(unit), "CRC20Alias: unsupported unit");
    }

    function _isUnits(string memory unit) internal view virtual returns (bool);

    function _unitsForAmount(uint256 amount, string memory unit) internal view virtual returns (uint256 units);

    function _amountForUnits(uint256 units, string memory unit) internal view virtual returns (uint256 amount);
}
