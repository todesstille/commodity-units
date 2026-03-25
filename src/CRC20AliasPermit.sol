// SPDX-License-Identifier: MIT
pragma solidity ^1.1.2;

import "./CRC20Alias.sol";
import "openzeppelin-contracts/token/CRC20/extensions/CRC20Permit.sol";
import "openzeppelin-contracts/utils/cryptography/EDDSA.sol";

abstract contract CRC20AliasPermit is CRC20Alias, CRC20Permit {
    bytes32 private constant _PERMIT_UNIT_TYPEHASH =
        keccak256("PermitUnit(address owner,address spender,uint256 amount,string unit,uint256 nonce,uint256 deadline)");

    constructor(string memory name_, string memory symbol_) CRC20Alias(name_, symbol_) CRC20Permit(name_) {}

    function permitUnit(
        address owner,
        address spender,
        uint256 amount,
        string memory unit,
        uint256 deadline,
        bytes memory signature
    ) public virtual {
        if (_isNativeUnit(unit)) {
            permit(owner, spender, amount, deadline, signature);
            emit ApprovalUnit(owner, spender, amount, unit, amount);
            return;
        }

        require(block.timestamp <= deadline, "CRC20AliasPermit: expired deadline");
        _requireSupportedUnit(unit);

        bytes32 unitHash = keccak256(bytes(unit));
        bytes32 structHash =
            keccak256(abi.encode(_PERMIT_UNIT_TYPEHASH, owner, spender, amount, unitHash, _useNonce(owner), deadline));
        bytes32 hash = _hashTypedDataV4(structHash);

        (address signer, EDDSA.RecoverError error) = EDDSA.tryRecover(hash, signature);
        require(error == EDDSA.RecoverError.NoError && signer == owner, "CRC20AliasPermit: invalid signature");

        uint256 nativeAmount = unitsForAmount(amount, unit);
        _approve(owner, spender, nativeAmount);
        emit ApprovalUnit(owner, spender, amount, unit, nativeAmount);
    }
}
