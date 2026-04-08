# cip: TBD

title: Unit-Aware Extension for CIP-20 (CIP-20-U)
description: Optional unit-aware aliases for CIP-20 tokens that expose balances, supply, allowances, transfers, approvals, and permits in alternative unit representations while preserving canonical native-unit behavior.
author: You (+ contributors)
status: Draft
tags: core, token, standard, units, shares
date: 2026-03-22

## Abstract

This proposal defines an optional **unit-aware extension** for **CIP-20** tokens. It standardizes a small surface for exposing and using alternative **unit representations** on top of the token's canonical **native units**.

The extension is designed to preserve full compatibility with canonical CIP-20 behavior while also supporting tokens whose alternative units are derived from a **dynamic global scale or rate**, including **shares-token** models where balances are stored in stable native units and converted into secondary units at call time.

The core standardizes:

* discovery of supported unit names;
* enumeration of supported unit names and discovery of a recommended default unit;
* conversion between native units and a named unit representation;
* read aliases for balances, total supply, and allowances;
* write aliases for transfers, transferFrom, and approvals;
* deterministic rounding rules;
* revert behavior for unsupported units;
* optional unit-aware events.

The proposal also defines optional extensions for:

* permit-based approvals in unit representations; and
* mint/burn-like wrappers in unit representations.

The only mandatory unit name is `"units"`, which represents the token's canonical native unit space.

## Motivation

CIP-20 tokens often store balances and allowances in a canonical internal unit space, but many integrations need to present or accept values in some alternative representation. In simple cases, that representation may be a fixed linear rescaling. In more advanced cases, especially shares-token systems, the alternative representation may depend on a **floating global scaling or rate coefficient** that changes over time.

Without a standard extension, each token exposes ad hoc helpers, different naming, different rounding, and different error handling. That fragmentation makes wallets, custodians, bridges, and other integrators harder to build correctly.

This proposal standardizes a minimal and general unit-aware layer while preserving the following properties:

* canonical CIP-20 balances, supply, allowances, transfers, and approvals remain authoritative;
* alternative units remain optional and implementation-defined;
* the standard works for both fixed-rate and floating-rate conversion models;
* the standard does not require any specific unit vocabulary beyond `"units"`.

## Specification

### Terminology

* **native units**: the token's canonical CIP-20 accounting units, used by `balanceOf`, `totalSupply`, `allowance`, `transfer`, `transferFrom`, and `approve`.
* **unit representation**: an alternative representation addressed by a string `unit`.
* **supported unit**: a unit string that the contract recognizes and for which the conversion rules are defined.

The extension is optional. A token that implements this proposal MUST still preserve canonical CIP-20 semantics.

### Mandatory Identity Unit

The only mandatory unit name is the exact string `"units"`.

For `"units"`:

* `supportsUnit("units")` MUST return `true`.
* `amountForUnits(x, "units")` MUST return `x`.
* `unitsForAmount(x, "units")` MUST return `x`.
* `balanceOfUnit(account, "units")` MUST return `balanceOf(account)`.
* `totalSupplyUnit("units")` MUST return `totalSupply()`.
* `allowanceUnit(owner, spender, "units")` MUST return `allowance(owner, spender)`.
* `transferUnit(to, x, "units")` MUST behave exactly like `transfer(to, x)`.
* `transferFromUnit(from, to, x, "units")` MUST behave exactly like `transferFrom(from, to, x)`.
* `approveUnit(spender, x, "units")` MUST behave exactly like `approve(spender, x)`.

No other unit name is mandatory.

### Unit Names

Except for `"units"`, this proposal does not standardize any concrete unit name.

* Implementations MAY support additional unit names.
* Supported unit names are implementation-defined.
* Implementations MAY support fixed-rate units, floating-rate units, or both.
* Implementations MAY choose to support aliases or synonyms, but this proposal does not require them.
* Implementations MAY choose any string comparison or normalization strategy internally, but this proposal does not require lowercase normalization or any canonical alias set.
* The unit string is part of the public API of the contract.
* Any normalization or comparison strategy used for unit strings is part of the public behavior of that contract.

As a result, one contract may support a unit name that another contract does not support, and except for `"units"` unit names are not assumed to be portable across contracts.

### Discovery

This proposal standardizes the following discovery functions:

```solidity
function supportsUnit(string calldata unit) external view returns (bool);
function supportedUnits() external view returns (string[] memory units);
function preferredUnit() external view returns (string memory unit);
```

Requirements:

* `supportsUnit("units")` MUST return `true`.
* `supportedUnits()` MUST return an array containing every supported unit string exactly once.
* `supportedUnits()` MUST contain `"units"`.
* For each element `u` returned by `supportedUnits()`, `supportsUnit(u)` MUST return `true`.
* For any unit string `u` such that `supportsUnit(u)` returns `true`, `u` MUST appear in the array returned by `supportedUnits()`.
* The ordering of the array returned by `supportedUnits()` is not significant.
* `preferredUnit()` MUST return a supported unit string.
* `preferredUnit()` is the recommended default display or integration unit exposed by the token.
* `preferredUnit()` MAY return `"units"`.
* Once a unit has been reported as supported by `supportsUnit(u) == true` or included in `supportedUnits()`, that unit MUST continue to be reported as supported and MUST continue to appear in `supportedUnits()` thereafter.
* The value returned by `preferredUnit()` MUST NOT change over time.
* Functions such as `recognizedUnits`, `unitCount`, `unitAt`, or similar are not part of this proposal.

### Conversion Core

This proposal standardizes conversion only between native units and a named unit representation:

```solidity
function amountForUnits(uint256 units, string calldata unit) external view returns (uint256 amount);
function unitsForAmount(uint256 amount, string calldata unit) external view returns (uint256 units);
```

Semantics:

* `amountForUnits(units, unit)` converts canonical native units into the requested unit representation.
* `unitsForAmount(amount, unit)` converts an amount expressed in the requested unit representation into canonical native units.
* This proposal does not require direct conversion from one non-native unit to another.
* For `"units"`, both functions MUST behave as identity functions.

### Rounding

Rounding is mandatory and defined by the **direction of conversion**:

* `unitsForAmount(amount, unit)` MUST use **ceil**.
* `amountForUnits(units, unit)` MUST use **floor**.

Therefore:

* unit amount -> native units MUST round up;
* native units -> unit amount MUST round down.

At a fixed conversion state, implementations MUST satisfy the following invariant:

```text
unitsForAmount(amountForUnits(x, u), u) <= x
```

This rule is important not only for write aliases, but for the general consistency of the conversion pair. In particular, it helps keep unit-denominated reads and writes coherent with each other, including the relationship between `allowanceUnit`, `approveUnit`, and `transferFromUnit` under the same conversion state.

### Unsupported Units

If a function defined by this proposal is called with an unsupported unit, it MUST revert.

This proposal does not standardize:

* a specific custom error;
* a specific revert string;
* a specific ABI error format.

The only normative requirement is: **unsupported unit => MUST revert**.

## Interfaces

```solidity
interface ICIP20U {
    function supportsUnit(string calldata unit) external view returns (bool);
    function supportedUnits() external view returns (string[] memory units);
    function preferredUnit() external view returns (string memory unit);

    function amountForUnits(uint256 units, string calldata unit) external view returns (uint256 amount);
    function unitsForAmount(uint256 amount, string calldata unit) external view returns (uint256 units);

    function balanceOfUnit(address account, string calldata unit) external view returns (uint256 amount);
    function totalSupplyUnit(string calldata unit) external view returns (uint256 amount);
    function allowanceUnit(address owner, address spender, string calldata unit) external view returns (uint256 amount);

    function transferUnit(address to, uint256 amount, string calldata unit) external returns (bool);
    function transferFromUnit(address from, address to, uint256 amount, string calldata unit) external returns (bool);
    function approveUnit(address spender, uint256 amount, string calldata unit) external returns (bool);
}
```

```solidity
interface ICIP20UPermit {
    function permitUnit(
        address owner,
        address spender,
        uint256 amount,
        string calldata unit,
        uint256 deadline,
        bytes calldata signature
    ) external;
}
```

```solidity
interface ICIP20UMintBurn {
    function mintUnit(address to, uint256 amount, string calldata unit) external;
    function burnUnit(uint256 amount, string calldata unit) external;
    function burnFromUnit(address from, uint256 amount, string calldata unit) external;
}
```

## Read Aliases

The following read aliases are standardized:

```solidity
function balanceOfUnit(address account, string calldata unit) external view returns (uint256 amount);
function totalSupplyUnit(string calldata unit) external view returns (uint256 amount);
function allowanceUnit(address owner, address spender, string calldata unit) external view returns (uint256 amount);
```

Normative semantics:

```text
balanceOfUnit(account, u) == amountForUnits(balanceOf(account), u)
totalSupplyUnit(u) == amountForUnits(totalSupply(), u)
allowanceUnit(owner, spender, u) == amountForUnits(allowance(owner, spender), u)
```

For `"units"`, these functions are exact aliases of the canonical CIP-20 views.

### Allowance Semantics

`allowanceUnit` is an alias for the canonical allowance under the current conversion model. It is **not** the same thing as the maximum `transferFrom` amount that is immediately executable at the current balance.

Therefore:

* `allowanceUnit` MUST depend only on canonical `allowance(owner, spender)` and the current conversion model.
* `allowanceUnit` MUST NOT depend on `balanceOf(owner)`.

## Write Aliases

The following write aliases are standardized:

```solidity
function transferUnit(address to, uint256 amount, string calldata unit) external returns (bool);
function transferFromUnit(address from, address to, uint256 amount, string calldata unit) external returns (bool);
function approveUnit(address spender, uint256 amount, string calldata unit) external returns (bool);
```

Normative semantics:

```text
transferUnit(to, amount, unit) MUST behave as transfer(to, unitsForAmount(amount, unit))
transferFromUnit(from, to, amount, unit) MUST behave as transferFrom(from, to, unitsForAmount(amount, unit))
approveUnit(spender, amount, unit) MUST behave as approve(spender, unitsForAmount(amount, unit))
```

Because `unitsForAmount` MUST use ceil, write aliases MUST convert the requested unit amount into native units by rounding upward.

For `"units"`, these functions are exact aliases of the canonical CIP-20 write functions.

## Optional Extensions

The core `ICIP20U` interface does not require canonical permit functionality.
The core `ICIP20U` interface also does not require canonical mint or burn functionality.

The following extensions are optional:

* permit-related behavior is defined by `ICIP20UPermit`;
* mint/burn-related behavior is defined by `ICIP20UMintBurn`.

If an implementation exposes one of these optional extensions, it MUST satisfy the corresponding rules below.

### Optional Permit Extension

Implementations are NOT required to support `permitUnit`.

`permitUnit` is an extension of the token's canonical permit mechanism.

If `permitUnit` is implemented:

* the contract MUST also implement canonical `permit`;
* it MUST use the following ABI;
* it MUST satisfy the semantics below.

```solidity
function permitUnit(
    address owner,
    address spender,
    uint256 amount,
    string calldata unit,
    uint256 deadline,
    bytes calldata signature
) external;
```

`permitUnit` uses the same domain separator as canonical `permit`.
`permitUnit` uses the same nonce sequence as canonical `permit`.
Successful execution of either `permit` or `permitUnit` MUST consume the current nonce and increment it by one.
Therefore, `permit` and `permitUnit` share nonce ordering and MAY interleave.
However, `permit` and `permitUnit` signatures are NOT interchangeable, because they use different typed messages.

This form is intended to fit chains and runtimes where signature handling does not expose `(v, r, s)` as the Solidity-level interface.

### Typed Intent

The typed-data intent for `permitUnit` is:

```text
PermitUnit(address owner,address spender,uint256 amount,string unit,uint256 nonce,uint256 deadline)
```

### Permit Semantics

`permitUnit` is a signed `approveUnit`.

Normative requirements:

* `permitUnit` signs `(amount, unit)`, not the resulting native-unit amount.
* `permitUnit(owner, spender, amount, unit, deadline, signature)` MUST behave as setting allowance to `unitsForAmount(amount, unit)` using a valid off-chain authorization from `owner`.
* `unitsForAmount(amount, unit)` MUST be evaluated at execution time, not at signing time.
* The resulting approval MUST be independent of the current balance of `owner`.
* For `"units"`, `permitUnit` MUST behave exactly like canonical `permit` on value `amount`.
* For an unsupported unit, `permitUnit` MUST revert.

### Dynamic-Unit Implication

For unit representations that depend on a floating scale or rate, the same signed `permitUnit` intent may resolve to a different native-unit allowance if executed at different times. This is expected behavior under this proposal.

### Optional Mint/Burn Extension

The core standard does NOT require canonical mint or burn functionality.

This extension applies only to tokens that already expose canonical mint and/or burn operations. If an implementation exposes `mintUnit`, `burnUnit`, or `burnFromUnit`, then those functions MUST use the following ABIs:

```solidity
function mintUnit(address to, uint256 amount, string calldata unit) external;
function burnUnit(uint256 amount, string calldata unit) external;
function burnFromUnit(address from, uint256 amount, string calldata unit) external;
```

Normative semantics:

```text
mintUnit(to, amount, unit) MUST behave as mint(to, unitsForAmount(amount, unit))
burnUnit(amount, unit) MUST behave as burn(unitsForAmount(amount, unit))
burnFromUnit(from, amount, unit) MUST behave as burnFrom(from, unitsForAmount(amount, unit))
```

For `"units"`, these functions MUST be exact aliases of the corresponding canonical mint and/or burn operations.

## Unit-Aware Events

Unit-aware events are optional.

Implementations MAY emit:

```solidity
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
```

Where:

* `unitAmount` is the amount passed to the external unit-aware function;
* `unit` is the requested unit string;
* `nativeAmount` is the canonical native-unit amount actually computed and used during execution.

If an implementation emits a unit-aware event, it MUST also emit the ordinary event required by the base standard.

Therefore:

* `transferUnit` and `transferFromUnit` MUST also emit canonical `Transfer(..., nativeAmount)`;
* `approveUnit` MUST also emit canonical `Approval(..., nativeAmount)`;
* if `permitUnit` is implemented, it MUST also emit canonical `Approval(..., nativeAmount)`.
* if `mintUnit`, `burnUnit`, or `burnFromUnit` are implemented, they follow the canonical event semantics of the underlying mint/burn operations, and unit-aware `TransferUnit` MAY be emitted additionally where applicable.

An optional unit-aware event does not replace the canonical base event.

## Floating-Scale and Shares-Token Semantics

This proposal is intended to work for tokens whose alternative unit representation depends on the current value of a global scale, exchange rate, index, accumulator, or similar stateful conversion coefficient.

This includes shares-token designs where:

* canonical balances and allowances are stored in stable native units;
* displayed or accepted alternative-unit amounts are derived dynamically at call time.

For such tokens:

* `balanceOfUnit`, `totalSupplyUnit`, and `allowanceUnit` MUST be evaluated using the conversion state current at the time of the view call.
* `transferUnit`, `transferFromUnit`, and `approveUnit` MUST be evaluated using the conversion state current at execution time.
* if implemented, `permitUnit`, `mintUnit`, `burnUnit`, and `burnFromUnit` MUST be evaluated using the conversion state current at execution time.
* previously observed unit-denominated values MAY become stale as the conversion state changes.
* `allowanceUnit` MUST remain a function of canonical allowance and the conversion model, and MUST NOT depend on the current balance of the owner.
* if implemented, `permitUnit` MUST remain a function of canonical allowance intent and the conversion model, and MUST NOT depend on the current balance of the owner.

This proposal does not require the conversion model to be static across time.

## Rationale

The extension preserves a strict separation between **canonical native accounting** and **alternative unit representation**.

That separation is necessary for compatibility and composability:

* integrations that only understand canonical CIP-20 continue to work unchanged;
* wallets and applications that need alternative units can use the unit-aware layer;
* shares-token designs can expose user-facing units without redefining canonical storage semantics.

The proposal standardizes only one mandatory unit, `"units"`, in order to avoid freezing domain-specific vocabulary into the base standard. That keeps the extension general enough for commodity-backed tokens, indexed tokens, shares tokens, vault-like systems, and other custom unit systems.

At the same time, the proposal standardizes explicit discovery of the full supported unit set and of a recommended default unit. This improves wallet and application interoperability without imposing any vocabulary beyond `"units"`. The supported unit set is monotonic: implementations may add newly supported units over time, but they may not stop reporting a unit once it has been reported as supported.

The proposal keeps the core interface intentionally small and does not require canonical permit, mint, or burn functionality. Those operations are described as optional extensions because many CIP-20 tokens do not expose them, while others do and still benefit from unit-aware wrappers.

The proposal also standardizes deterministic rounding. Rounding up when converting from unit amount to native units ensures the canonical execution is large enough to satisfy the user-declared unit amount under the current conversion state. Rounding down when converting from native units to a unit amount prevents over-reporting.

## Security Considerations

Implementers and integrators should account for the following:

* Alternative-unit values may be time-sensitive if the conversion model depends on a mutable global scale or rate.
* A previously quoted `balanceOfUnit`, `totalSupplyUnit`, or `allowanceUnit` value may become stale before later use.
* Integrators MAY cache `preferredUnit()` as a stable default unit, but they MUST NOT assume that any unit other than `"units"` is portable across contracts.
* `allowanceUnit` is not a balance-aware spendability check and MUST NOT be interpreted as the currently executable transfer size.
* Unsupported units revert, so callers should not assume a default `0` or `false` behavior.
* If `permitUnit` is implemented, a signed `permitUnit` intent may resolve to a different native-unit allowance depending on when it is executed.
* If optional mint/burn wrappers are implemented, callers should expect unit conversion to be evaluated at execution time there as well.
* Implementers should ensure their conversion logic is internally consistent for both fixed-rate and floating-rate units, especially around rounding boundaries and state transitions.

## Backwards Compatibility

This proposal is fully backward-compatible with canonical CIP-20 behavior.

Contracts and tools that ignore the extension continue to operate entirely in native units through the ordinary CIP-20 interface. The unit-aware layer is additive and optional.

## Copyright

CC0
