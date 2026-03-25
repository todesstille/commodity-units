# cip: TBD

title: Unit-Aware Alias Extensions for CBC-20 (CIP-20-U)
description: Optional aliases to query balances/supply and perform transfers/approvals in human units (grams/oz/kg) while preserving CBC-20 compatibility.
author: You (+ contributors)
status: Draft
tags: cbc, token, standard, ux
date: 2025-09-14

## Abstract

This proposal standardizes **alias functions** that let wallets/apps **read and move value in human units**—`"g"`, `"oz"`, `"kg"`—without breaking CBC-20’s canonical behavior (which remains in **token units**). It specifies method names, accepted unit strings, rounding rules, and recommended events/errors. It **extends** the CBC-20 token standard (CIP-20).&#x20;

## Motivation

CBC-20 (a.k.a. ERC-20 on Core) is unit-agnostic; UX for asset-backed tokens often needs **grams/ounces/kilograms**. Ad-hoc helpers fragment the ecosystem. A small, optional, **portable alias layer** solves this while keeping DEXes/routers fully compatible with CBC-20.&#x20;

## Specification

### Conventions

* Canonical interface = **CBC-20 (CIP-20)**. All aliases are **optional** and MUST NOT change CBC-20 behavior.&#x20;
* Unit strings (case-insensitive; MUST be normalized to lowercase before compare):

  * `"units"` (canonical CBC-20 units)
  * `"g"`, `"gram"`, `"grams"` → **micrograms** (integer = grams × 1e6)
  * `"oz"`, `"ounce"`, `"ounces"` → **nano troy ounces** (integer = oz × 1e9)
  * `"kg"`, `"kilogram"`, `"kilograms"` → **micro-kilograms** (integer = kg × 1e6)
* Rounding:

  * **amount→units** conversions MUST use **ceil** (receiver gets **at least** the requested physical amount).
  * **units→amount** conversions SHOULD use **floor** (no over-reporting).
* Unknown unit handling: functions that **return a value** MUST return **0**; functions that **change state** MUST return **false** and perform **no state change**.

### Methods

> Notes: Syntax shown in Solidity/Ylem 0.8.x style. Return values MUST be checked by callers (aligns with CIP-20 guidance).&#x20;

#### Reads (aliases)

```solidity
function balance(address holder) external view returns (uint256);
function balance(address holder, string unit) external view returns (uint256);     // "units"|"g"|"oz"|"kg" ; unknown→0

function supply() external view returns (uint256);                                  // alias of totalSupply()
function supply(string unit) external view returns (uint256);                      // unknown→0

function allowance(address owner, address spender, string unit) external view returns (uint256); // unknown→0

function unitsForAmount(uint256 amount, string unit) external view returns (uint256 units, bool ok);
function amountForUnits(uint256 units, string unit) external view returns (uint256 amount, bool ok);
```

Semantics:

* `balance(holder)` == `balanceOf(holder)` in **units**.
* `balance(holder, unit)` converts to requested unit.
* `supply()` == `totalSupply()` in units; `supply(unit)` converts.
* `allowance(..., unit)` is a **view** in the requested unit (underlying allowance remains in units).
* Quote helpers give deterministic conversions for UIs.

#### Writes (aliases)

```solidity
function transferAs(address to, uint256 amount) external returns (bool);                   // alias of transfer(to, amount) in units
function transferAs(address to, uint256 amount, string unit) external returns (bool);      // unknown unit→false

function transferFromAs(address from, address to, uint256 amount) external returns (bool); // alias of transferFrom in units
function transferFromAs(address from, address to, uint256 amount, string unit) external returns (bool); // unknown→false

function approveAs(address spender, uint256 amount) external returns (bool);               // alias of approve in units
function approveAs(address spender, uint256 amount, string unit) external returns (bool);  // unknown→false
```

Optional (if the token supports EIP-2612/CBC-Permit):

```solidity
function permitAs(
  address owner,
  address spender,
  uint256 amount,
  string unit,
  uint256 deadline,
  uint8 v, bytes32 r, bytes32 s
) external;
```

#### Events (optional but RECOMMENDED)

To aid indexers/UX while preserving CBC-20 `Transfer/Approval` semantics:&#x20;

```solidity
event TransferInUnit(address indexed from, address indexed to, uint256 amount, string unit);
event ApprovalInUnit(address indexed owner, address indexed spender, uint256 amount, string unit);
```

* MUST be **emitted in addition** to standard CBC-20 events when aliases are used.

#### Errors (optional but RECOMMENDED)

```solidity
error UnknownUnit(string unit);
error UnitConversionOverflow();
```

* If implementers prefer **reverts** to “0/false on unknown unit”, they SHOULD use `UnknownUnit(unit)`.

### Interface Detection (optional)

Implementers MAY expose:

```solidity
function supportsUnitAliases() external pure returns (bool); // returns true
function recognizedUnits() external pure returns (string[] memory); // e.g., ["units","g","oz","kg"]
```

(ERC-165 isn’t mandated by CIP-20; this keeps alignment. )

## Rationale

* **Backwards-compatible**: All CBC-20 methods remain unchanged; DEXes/routers use canonical units.&#x20;
* **Human-centric UX**: Wallets can display balances/approvals and send transfers in grams/oz/kg.
* **Deterministic math**: Ceil on debit-side conversions guarantees receivers aren’t shorted; floor on views avoids overstating balances.
* **String units** chosen for readability; implementers may normalize to `lowercase` via `keccak256` comparisons on-chain.

## Security Considerations

* **Do not** reinterpret CBC-20 functions to mean grams (that would break composability). Keep aliases separate.&#x20;
* Strings are gas-heavier; use alias methods primarily at UI edges, not in hot loops.
* For **rebasing-in-view** tokens (e.g., grams derived via a global scale): perform any pending global updates **before** conversions to prevent stale math.

## Reference Implementation (minimal)

Below are signature stubs (logic intentionally omitted). A full example is provided in the working repo (see your latest contract where these are implemented).

```solidity
interface ICIP20U {
  // Reads
  function balance(address holder) external view returns (uint256);
  function balance(address holder, string calldata unit) external view returns (uint256);
  function supply() external view returns (uint256);
  function supply(string calldata unit) external view returns (uint256);
  function allowance(address owner, address spender, string calldata unit) external view returns (uint256);
  function unitsForAmount(uint256 amount, string calldata unit) external view returns (uint256 units, bool ok);
  function amountForUnits(uint256 units, string calldata unit) external view returns (uint256 amount, bool ok);

  // Writes
  function transferAs(address to, uint256 amount) external returns (bool);
  function transferAs(address to, uint256 amount, string calldata unit) external returns (bool);
  function transferFromAs(address from, address to, uint256 amount) external returns (bool);
  function transferFromAs(address from, address to, uint256 amount, string calldata unit) external returns (bool);
  function approveAs(address spender, uint256 amount) external returns (bool);
  function approveAs(address spender, uint256 amount, string calldata unit) external returns (bool);

  // Optional permit wrapper
  function permitAs(address owner, address spender, uint256 amount, string calldata unit,
                    uint256 deadline, uint8 v, bytes32 r, bytes32 s) external;

  // Optional events
  event TransferInUnit(address indexed from, address indexed to, uint256 amount, string unit);
  event ApprovalInUnit(address indexed owner, address indexed spender, uint256 amount, string unit);
}
```

## Backwards Compatibility

Completely backward-compatible: contracts and tools that only know CBC-20 continue to work unchanged. Aliases are **opt-in sugar** for UX and integrations.&#x20;

## Copyright

CC0, same spirit as CIP-20
