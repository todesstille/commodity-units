// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/* =========================================================
   CommodityUnitsUpgradeable (CBC-20 / ERC-20 compatible)
   - UUPS upgradable, 6 decimals, ERC20Permit (EIP-2612)
   - Non-rebasing ERC-20 "units"; grams view via global scale (RAY)
   - Strict UTC calendar-month fee; permissionless fallback
   - Auto-rebase on interactions (NO lock, NO reward)
   - Fallback rebase pays FIXED reward of 0.01 gram (default)
   - Fee hard cap = 2% (200 bps). Time-based step-down schedule:
       baseFeeBps -> step down every stepMonths until floorFeeBps
   - Units & precisions:
       * ERC-20 decimals = 6
       * All "grams" arguments/returns are in micrograms (1e-6 g)
       * All "ounces" arguments/returns are in nano troy ounces (1e-9 oz t)
   ========================================================= */

import "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20PermitUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";

/* ---------- Minimal DateLibrary (MIT) ----------
   Provides: timestampFromDate, timestampToDate, diffMonths
-------------------------------------------------- */
library DateLibrary {
    uint constant SECONDS_PER_DAY = 24 * 60 * 60;
    int  constant OFFSET19700101  = 2440588;

    function _daysFromDate(uint y, uint m, uint d) internal pure returns (uint _days) {
        require(y >= 1970, "year<1970");
        int _y = int(y); int _m = int(m); int _d = int(d);
        int __days = _d - 32075
          + 1461 * (_y + 4800 + (_m - 14)/12) / 4
          + 367 * (_m - 2 - ((_m - 14)/12)*12) / 12
          - 3 * ((_y + 4900 + (_m - 14)/12) / 100) / 4
          - OFFSET19700101;
        _days = uint(__days);
    }

    function _daysToDate(uint _days) internal pure returns (uint y, uint m, uint d) {
        int __days = int(_days);
        int L = __days + 68569 + OFFSET19700101;
        int N = 4 * L / 146097;
        L = L - (146097 * N + 3) / 4;
        int _y = 4000 * (L + 1) / 1461001;
        L = L - 1461 * _y / 4 + 31;
        int _m = 80 * L / 2447;
        int _d = L - 2447 * _m / 80;
        L = _m / 11;
        _m = _m + 2 - 12 * L;
        _y = 100 * (N - 49) + _y + L;
        y = uint(_y); m = uint(_m); d = uint(_d);
    }

    function timestampFromDate(uint y, uint m, uint d) internal pure returns (uint ts) {
        ts = _daysFromDate(y, m, d) * SECONDS_PER_DAY;
    }

    function timestampToDate(uint ts) internal pure returns (uint y, uint m, uint d) {
        uint _days = ts / SECONDS_PER_DAY;
        (y, m, d) = _daysToDate(_days);
    }

    function diffMonths(uint fromTs, uint toTs) internal pure returns (uint months) {
        require(toTs >= fromTs, "neg");
        (uint y1, uint m1, ) = timestampToDate(fromTs);
        (uint y2, uint m2, ) = timestampToDate(toTs);
        int a = int(y2) * 12 + int(m2);
        int b = int(y1) * 12 + int(m1);
        months = uint(a - b);
    }
}

/* ------------------ Token (UUPS upgradable) ------------------ */
contract CommodityUnitsUpgradeable is
    Initializable,
    ERC20Upgradeable,
    ERC20PermitUpgradeable,
    AccessControlUpgradeable,
    UUPSUpgradeable
{
    // -------- Hard caps & constants (upgrade-guarded) --------
    uint256 public constant MAX_FEE_BPS_CAP = 200;        // 2.00%/month hard cap
    uint256 private constant RAY = 1e27;                  // 1.0 in 27-decimal fixed-point
    uint256 private constant OZ_TR_OUNCE_GRAMS_1e9 = 31_103_476_800; // 31.1034768 g * 1e9

    // -------- Roles --------
    bytes32 public constant MINTER_ROLE   = keccak256("MINTER_ROLE");
    bytes32 public constant REDEEMER_ROLE = keccak256("REDEEMER_ROLE");

    // -------- Scale-based grams view --------
    // grams per unit = RAY / scaleRay  (scaleRay grows over time)
    uint256 public scaleRay;            // starts at RAY (1.0)
    uint256 public lastPeriodId;        // yyyymm of last rebased month (UTC)
    address public feeTreasury;         // receives skim (in units)

    // -------- Fee schedule (step-down over time) --------
    uint256 public baseFeeBps;          // starting monthly fee (<= cap)
    uint256 public floorFeeBps;         // min monthly fee (<= base)
    uint256 public stepDownBps;         // drop per step (e.g., 10 bps)
    uint256 public stepMonths;          // months per step (e.g., 12)
    uint256 public launchPeriodId;      // yyyymm at deployment (schedule anchor)

    // -------- Fallback caller reward (fixed grams, micrograms scale) --------
    uint256 public callerRewardGrams;   // default 10_000 (== 0.01 g)

    // -------- Events --------
    event CalendarRebase(
        uint256 fromPeriodId,
        uint256 toPeriodId,
        uint256 monthsApplied,
        uint256 feeBpsApplied, // fee used for the *last* step of this call (informational)
        uint256 removedGramsTotal, // micrograms removed (view delta)
        uint256 newScaleRAY,
        uint256 rewardUnitsToCaller,
        uint256 rewardUnitsToTreasury
    );
    event MintByGrams(address indexed to, uint256 grams, uint256 unitsOut);
    event MintByOunces(address indexed to, uint256 ounces, uint256 grams, uint256 unitsOut);
    event RedeemGrams(address indexed from, address indexed ops, uint256 grams, bytes32 ref);
    event TransferByGrams(address indexed from, address indexed to, uint256 grams, uint256 unitsSent);

    /* ---------------- Initializer ---------------- */
    function initialize(
        string memory name_,
        string memory symbol_,
        address admin,
        address _feeTreasury,
        // fee schedule params
        uint256 _baseFeeBps,     // 0 → default 100 bps (1.00%/mo)
        uint256 _floorFeeBps,    // e.g., 25 bps (<= base)
        uint256 _stepDownBps,    // e.g., 10 bps per step
        uint256 _stepMonths,     // e.g., 12 months per step
        // fallback reward (micrograms)
        uint256 initialCallerRewardGrams // 0 → default 10_000 (0.01 g)
    ) external initializer {
        require(admin != address(0) && _feeTreasury != address(0), "zero addr");

        __ERC20_init(name_, symbol_);
        __ERC20Permit_init(name_);
        __AccessControl_init();
        __UUPSUpgradeable_init();

        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(MINTER_ROLE,   admin);
        _grantRole(REDEEMER_ROLE, admin);

        feeTreasury = _feeTreasury;

        baseFeeBps  = (_baseFeeBps == 0) ? 100 : _baseFeeBps;
        require(baseFeeBps <= MAX_FEE_BPS_CAP, "base fee > cap");

        // floor must be <= base and <= cap
        floorFeeBps = _floorFeeBps;
        require(floorFeeBps <= baseFeeBps && floorFeeBps <= MAX_FEE_BPS_CAP, "bad floor");

        // step config (optional; if stepMonths==0 or stepDownBps==0, no step-down)
        stepDownBps = _stepDownBps;
        stepMonths  = _stepMonths;

        callerRewardGrams = (initialCallerRewardGrams == 0) ? 10_000 : initialCallerRewardGrams;

        scaleRay = RAY;

        // schedule anchors
        (uint y, uint m, ) = DateLibrary.timestampToDate(block.timestamp);
        lastPeriodId   = y * 100 + m;
        launchPeriodId = lastPeriodId;
    }

    /* -------------- UUPS upgrade authorization & guard -------------- */
    function _authorizeUpgrade(address newImpl) internal override onlyRole(DEFAULT_ADMIN_ROLE) {
        // keep cap == 200 bps
        (bool ok, bytes memory data) = newImpl.staticcall(abi.encodeWithSignature("MAX_FEE_BPS_CAP()"));
        require(ok && data.length >= 32 && abi.decode(data,(uint256)) == MAX_FEE_BPS_CAP, "cap changed");
        // keep decimals == 6
        (ok, data) = newImpl.staticcall(abi.encodeWithSignature("decimals()"));
        require(ok && data.length >= 32 && abi.decode(data,(uint8)) == 6, "decimals mismatch");
    }

    /* ---------------- ERC-20 config ---------------- */
    function decimals() public view override returns (uint8) { return 6; }

    /* ---------------- Views: grams / schedule ---------------- */
    /// grams per unit (micrograms)
    function gramsPerUnit() external view returns (uint256) {
        return (1e6 * RAY) / scaleRay;
    }

    /// balance in grams (micrograms)
    function balanceOfGrams(address account) public view returns (uint256 grams) {
        grams = (balanceOf(account) * RAY) / scaleRay;
    }

    /// balance in troy ounces (nano-ounces, 1e-9 oz t)
    function balanceOfOunces(address account) external view returns (uint256 ounces) {
        uint256 grams = balanceOfGrams(account);
        ounces = (grams * 1e12) / OZ_TR_OUNCE_GRAMS_1e9; // (µg * 1e12) / (g*1e9) = n-oz
    }

    function monthsDue() public view returns (uint256) {
        uint lastY = lastPeriodId / 100;
        uint lastM = lastPeriodId % 100;
        uint lastStart = DateLibrary.timestampFromDate(lastY, lastM, 1);
        (uint cy, uint cm, ) = DateLibrary.timestampToDate(block.timestamp);
        uint currStart = DateLibrary.timestampFromDate(cy, cm, 1);
        return DateLibrary.diffMonths(lastStart, currStart);
    }

    function nextRebaseBoundary() external view returns (uint256 boundaryTs, bool alreadyDue) {
        uint mDue = monthsDue();
        (uint cy, uint cm, ) = DateLibrary.timestampToDate(block.timestamp);
        uint currStart = DateLibrary.timestampFromDate(cy, cm, 1);
        if (mDue > 0) return (currStart, true);
        uint ny = cy; uint nm = cm + 1; if (nm == 13) { nm = 1; ny += 1; }
        return (DateLibrary.timestampFromDate(ny, nm, 1), false);
    }

    /// Current fee for this month from the step-down schedule
    function currentFeeBps() public view returns (uint256) {
        if (stepMonths == 0 || stepDownBps == 0) return baseFeeBps;

        uint ly = launchPeriodId / 100;
        uint lm = launchPeriodId % 100;
        uint lstart = DateLibrary.timestampFromDate(ly, lm, 1);
        (uint cy, uint cm, ) = DateLibrary.timestampToDate(block.timestamp);
        uint cstart = DateLibrary.timestampFromDate(cy, cm, 1);

        uint mElapsed = DateLibrary.diffMonths(lstart, cstart);
        uint steps = mElapsed / stepMonths;
        uint256 totalDrop = stepDownBps * steps;

        if (totalDrop >= baseFeeBps) return floorFeeBps;
        uint256 eff = baseFeeBps - totalDrop;
        if (eff < floorFeeBps) return floorFeeBps;
        return eff;
    }

    /// Convenience: name, ticker, decimals
    function tokenMetadata() external view returns (string memory, string memory, uint8) {
        return (name(), symbol(), decimals());
    }

    /* ---------------- Admin: schedule tuning (down-only) ---------------- */
    function setBaseFeeBps(uint256 newBase) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(newBase <= MAX_FEE_BPS_CAP, "fee>cap");
        require(newBase <= baseFeeBps, "cannot raise base");
        require(newBase >= floorFeeBps, "base<floor");
        baseFeeBps = newBase;
    }

    function setFloorFeeBps(uint256 newFloor) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(newFloor <= MAX_FEE_BPS_CAP, "floor>cap");
        require(newFloor <= baseFeeBps, "floor>base");
        floorFeeBps = newFloor;
    }

    function setStepSchedule(uint256 newStepDownBps, uint256 newStepMonths) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (stepDownBps == 0 || stepMonths == 0) {
            stepDownBps = newStepDownBps;
            stepMonths  = newStepMonths;
        } else {
            require(newStepDownBps <= stepDownBps || newStepMonths >= stepMonths, "cannot harden");
            stepDownBps = newStepDownBps;
            stepMonths  = newStepMonths;
        }
    }

    function setFeeTreasury(address t) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(t != address(0), "zero");
        feeTreasury = t;
    }

    /// Set fixed fallback reward in grams (micrograms scale). Example: 10_000 = 0.01 g.
    function setCallerRewardGrams(uint256 grams) external onlyRole(DEFAULT_ADMIN_ROLE) {
        callerRewardGrams = grams;
    }

    // =========================================================
    //                      AUTO-REBASE HOOKS
    // =========================================================
    function transfer(address to, uint256 amount) public override returns (bool) {
        _rebaseCalendarIfDue(false);
        return super.transfer(to, amount);
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        _rebaseCalendarIfDue(false);
        return super.transferFrom(from, to, amount);
    }

    // =========================================================
    //                          MINTING
    // =========================================================
    /// Mint by grams (micrograms). Units = ceil(grams * scale / RAY).
    function mintByGrams(address to, uint256 grams)
        external onlyRole(MINTER_ROLE) returns (uint256 unitsOut)
    {
        require(to != address(0) && grams > 0, "args");
        _rebaseCalendarIfDue(false);
        unitsOut = _unitsForGrams(grams);
        _mint(to, unitsOut);
        emit MintByGrams(to, grams, unitsOut);
    }

    /// Mint by troy ounces (nano-ounces, 1e-9 oz t). Converts to grams then mints.
    function mintByOunces(address to, uint256 ounces)
        external onlyRole(MINTER_ROLE) returns (uint256 unitsOut, uint256 grams)
    {
        require(to != address(0) && ounces > 0, "args");
        _rebaseCalendarIfDue(false);
        grams = (ounces * OZ_TR_OUNCE_GRAMS_1e9) / 1e12;
        unitsOut = _unitsForGrams(grams);
        _mint(to, unitsOut);
        emit MintByOunces(to, ounces, grams, unitsOut);
    }

    // =========================================================
    //                         REDEMPTION
    // =========================================================
    /// Burn units equal to ceil(grams * scale / RAY) and handle off-chain settlement.
    function redeemGrams(address from, uint256 grams, address ops, bytes32 ref)
        external onlyRole(REDEEMER_ROLE) returns (uint256 unitsBurned)
    {
        require(from != address(0) && ops != address(0) && grams > 0, "args");
        _rebaseCalendarIfDue(false);
        unitsBurned = _unitsForGrams(grams);
        _burn(from, unitsBurned);
        emit RedeemGrams(from, ops, grams, ref);
    }

    // =========================================================
    //                       TRANSFER BY GRAMS
    // =========================================================
    function _unitsForGrams(uint256 grams) internal view returns (uint256 units) {
        // grams is micrograms (1e-6 g)
        // units = ceil( grams * scale / RAY )
        units = (grams * scaleRay + RAY - 1) / RAY;
    }

    function transferGrams(address to, uint256 grams)
        external returns (uint256 unitsSent)
    {
        require(to != address(0) && grams > 0, "args");
        _rebaseCalendarIfDue(false);
        unitsSent = _unitsForGrams(grams);
        _transfer(msg.sender, to, unitsSent);
        emit TransferByGrams(msg.sender, to, grams, unitsSent);
    }

    function transferFromGrams(address from, address to, uint256 grams)
        external returns (uint256 unitsSent)
    {
        require(from != address(0) && to != address(0) && grams > 0, "args");
        _rebaseCalendarIfDue(false);
        unitsSent = _unitsForGrams(grams);
        _spendAllowance(from, msg.sender, unitsSent);
        _transfer(from, to, unitsSent);
        emit TransferByGrams(from, to, grams, unitsSent);
    }

    // =========================================================
    //            PERMISSIONLESS CALENDAR REBASE (fallback)
    // =========================================================
    function rebaseCalendarIfDue() external returns (uint256 monthsApplied, uint256 removedGramsTotal) {
        (monthsApplied, removedGramsTotal,,) = _rebaseCalendarIfDue(true);
    }

    // =========================================================
    //                    INTERNAL REBASE LOGIC
    // =========================================================
    function _applyOneRebase(uint256 bps, bool reward)
        internal
        returns (uint256 removedGrams, uint256 unitsToTreas, uint256 unitsToCaller)
    {
        uint256 oldScale = scaleRay;
        uint256 denom = 10000 - bps;               // (1 - fee)
        // newScale = ceil(oldScale * 10000 / denom)
        uint256 newScale = (oldScale * 10000 + denom - 1) / denom;
        if (newScale == oldScale) {
            // bps could be 0; nothing changes but we still emit later
        }
        scaleRay = newScale;

        uint256 supply = totalSupply();
        // skim units = ceil(supply * bps / (1 - fee)) = ceil(supply * bps / denom)
        uint256 unitsTotal = (supply * bps + denom - 1) / denom;

        if (reward && callerRewardGrams > 0) {
            uint256 unitsReward = (callerRewardGrams * newScale + RAY - 1) / RAY;
            if (unitsReward > unitsTotal) unitsReward = unitsTotal;
            unitsToCaller = unitsReward;
        }
        unitsToTreas = unitsTotal - unitsToCaller;

        if (unitsToTreas  > 0) _mint(feeTreasury, unitsToTreas);
        if (unitsToCaller > 0) _mint(msg.sender, unitsToCaller);

        // grams removed (view delta), micrograms scale
        uint256 beforeG = (supply * RAY) / oldScale;
        uint256 afterG  = (supply * RAY) / newScale;
        removedGrams = beforeG - afterG;
    }

    function _rebaseCalendarIfDue(bool reward)
        internal
        returns (uint256 monthsApplied, uint256 removedGramsTotal, uint256 unitsToTreasTotal, uint256 unitsToCallerTotal)
    {
        uint lastY = lastPeriodId / 100;
        uint lastM = lastPeriodId % 100;
        uint lastStart = DateLibrary.timestampFromDate(lastY, lastM, 1);

        (uint cy, uint cm, ) = DateLibrary.timestampToDate(block.timestamp);
        uint currStart = DateLibrary.timestampFromDate(cy, cm, 1);

        uint months = DateLibrary.diffMonths(lastStart, currStart);
        if (months == 0) return (0,0,0,0);

        uint256 bpsApplied = 0;

        for (uint i = 0; i < months; i++) {
            uint256 bps = currentFeeBps();
            bpsApplied = bps; // last used
            (uint256 removed, uint256 toTreas, uint256 toCaller) = _applyOneRebase(bps, reward);
            removedGramsTotal += removed;
            unitsToTreasTotal += toTreas;
            unitsToCallerTotal += toCaller;
        }

        uint256 fromPid = lastY * 100 + lastM;
        lastPeriodId = cy * 100 + cm;

        emit CalendarRebase(
            fromPid,
            lastPeriodId,
            months,
            bpsApplied,
            removedGramsTotal,
            scaleRay,
            unitsToCallerTotal,
            unitsToTreasTotal
        );
        return (months, removedGramsTotal, unitsToTreasTotal, unitsToCallerTotal);
    }

    /* ---------------- UUPS storage gap ---------------- */
    uint256[32] private __gap;
}
