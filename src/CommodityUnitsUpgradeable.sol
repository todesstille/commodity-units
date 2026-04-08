// SPDX-License-Identifier: MIT
pragma solidity ^1.1.2;

import "./CRC20AliasUpgradeable.sol";
import "openzeppelin-contracts-upgradeable/token/CRC20/extensions/CRC20PermitUpgradeable.sol";
import "openzeppelin-contracts-upgradeable/access/AccessControlUpgradeable.sol";
import "openzeppelin-contracts-upgradeable/utils/cryptography/EDDSAUpgradeable.sol";
import "openzeppelin-contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {Initializable} from "openzeppelin-contracts-upgradeable/proxy/utils/Initializable.sol";

contract CommodityUnitsUpgradeable is
    Initializable,
    CRC20AliasUpgradeable,
    CRC20PermitUpgradeable,
    AccessControlUpgradeable,
    UUPSUpgradeable
{
    uint256 public constant MAX_FEE_BPS_CAP = 200;
    uint256 public constant RAY = 1e27;
    uint256 private constant SECONDS_PER_DAY = 24 * 60 * 60;
    int256 private constant OFFSET19700101 = 2440588;
    uint256 private constant OZ_TR_OUNCE_GRAMS_1e9 = 31_103_476_800;
    bytes32 private constant _PERMIT_UNIT_TYPEHASH =
        keccak256("PermitUnit(address owner,address spender,uint256 amount,string unit,uint256 nonce,uint256 deadline)");

    bytes32 public constant MINTER_ROLE = keccak256("MINTER_ROLE");
    bytes32 public constant REDEEMER_ROLE = keccak256("REDEEMER_ROLE");

    bytes32 private constant _G_HASH = keccak256("g");
    bytes32 private constant _GRAM_HASH = keccak256("gram");
    bytes32 private constant _GRAMS_HASH = keccak256("grams");
    bytes32 private constant _OZ_HASH = keccak256("oz");
    bytes32 private constant _OUNCE_HASH = keccak256("ounce");
    bytes32 private constant _OUNCES_HASH = keccak256("ounces");
    bytes32 private constant _KG_HASH = keccak256("kg");
    bytes32 private constant _KILOGRAM_HASH = keccak256("kilogram");
    bytes32 private constant _KILOGRAMS_HASH = keccak256("kilograms");

    event CalendarRebase(
        uint256 fromTimestamp,
        uint256 toTimestamp,
        uint256 monthsApplied,
        uint256 feeBpsApplied,
        uint256 removedGramsTotal,
        uint256 newScaleRay,
        uint256 rewardUnitsToCaller,
        uint256 rewardUnitsToTreasury
    );

    uint256 public scaleRay;
    uint256 public lastRebaseTime;
    address public feeTreasury;
    uint256 public baseFeeBps;
    uint256 public floorFeeBps;
    uint256 public stepDownBps;
    uint256 public stepMonths;
    uint256 public launchTime;
    uint256 public callerRewardGrams;

    struct Date {
        uint16 year;
        uint8 month;
    }

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(
        string memory name_,
        string memory symbol_,
        address admin,
        address feeTreasury_,
        uint256 baseFeeBps_,
        uint256 floorFeeBps_,
        uint256 stepDownBps_,
        uint256 stepMonths_,
        uint256 callerRewardGrams_
    ) external initializer {
        require(!_isZeroAddress(admin), "CommodityUnits: zero admin");
        require(!_isZeroAddress(feeTreasury_), "CommodityUnits: zero treasury");
        require(baseFeeBps_ <= MAX_FEE_BPS_CAP, "CommodityUnits: base fee too high");
        require(floorFeeBps_ <= baseFeeBps_, "CommodityUnits: bad floor fee");

        __CRC20Alias_init(name_, symbol_);
        __CRC20Permit_init(name_);
        __AccessControl_init();
        __UUPSUpgradeable_init();

        scaleRay = RAY;
        lastRebaseTime = block.timestamp;
        feeTreasury = feeTreasury_;
        baseFeeBps = baseFeeBps_;
        floorFeeBps = floorFeeBps_;
        stepDownBps = stepDownBps_;
        stepMonths = stepMonths_;
        launchTime = block.timestamp;
        callerRewardGrams = callerRewardGrams_;

        _grantRole(DEFAULT_ADMIN_ROLE, admin);
    }

    function decimals() public view virtual override returns (uint8) {
        return 6;
    }

    function transfer(address to, uint256 amount) public virtual override returns (bool) {
        _rebaseCalendarIfDue(false);
        return super.transfer(to, amount);
    }

    function transferFrom(address from, address to, uint256 amount) public virtual override returns (bool) {
        _rebaseCalendarIfDue(false);
        return super.transferFrom(from, to, amount);
    }

    function addMinter(address account) external onlyRole(DEFAULT_ADMIN_ROLE) {
        _grantRole(MINTER_ROLE, account);
    }

    function removeMinter(address account) external onlyRole(DEFAULT_ADMIN_ROLE) {
        _revokeRole(MINTER_ROLE, account);
    }

    function addRedeemer(address account) external onlyRole(DEFAULT_ADMIN_ROLE) {
        _grantRole(REDEEMER_ROLE, account);
    }

    function removeRedeemer(address account) external onlyRole(DEFAULT_ADMIN_ROLE) {
        _revokeRole(REDEEMER_ROLE, account);
    }

    function setBaseFeeBps(uint256 newBaseFeeBps) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(newBaseFeeBps <= MAX_FEE_BPS_CAP, "CommodityUnits: base fee too high");
        require(newBaseFeeBps >= floorFeeBps, "CommodityUnits: base fee below floor");
        require(newBaseFeeBps <= baseFeeBps, "CommodityUnits: cannot raise base fee");
        baseFeeBps = newBaseFeeBps;
    }

    function setFloorFeeBps(uint256 newFloorFeeBps) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(newFloorFeeBps <= MAX_FEE_BPS_CAP, "CommodityUnits: floor fee too high");
        require(newFloorFeeBps <= baseFeeBps, "CommodityUnits: floor fee above base");
        floorFeeBps = newFloorFeeBps;
    }

    function setStepSchedule(uint256 newStepDownBps, uint256 newStepMonths) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (stepDownBps == 0 || stepMonths == 0) {
            stepDownBps = newStepDownBps;
            stepMonths = newStepMonths;
            return;
        }

        require(
            newStepDownBps <= stepDownBps || newStepMonths >= stepMonths,
            "CommodityUnits: cannot harden schedule"
        );
        stepDownBps = newStepDownBps;
        stepMonths = newStepMonths;
    }

    function setFeeTreasury(address newFeeTreasury) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(!_isZeroAddress(newFeeTreasury), "CommodityUnits: zero treasury");
        feeTreasury = newFeeTreasury;
    }

    function setCallerRewardGrams(uint256 newCallerRewardGrams) external onlyRole(DEFAULT_ADMIN_ROLE) {
        callerRewardGrams = newCallerRewardGrams;
    }

    function mint(address to, uint256 amount, string memory unit)
        external
        virtual
        onlyRole(MINTER_ROLE)
        returns (uint256 nativeAmount)
    {
        _rebaseCalendarIfDue(false);
        nativeAmount = _mintUnit(to, amount, unit);
    }

    function burn(address from, uint256 amount, string memory unit)
        external
        virtual
        onlyRole(REDEEMER_ROLE)
        returns (uint256 nativeAmount)
    {
        _rebaseCalendarIfDue(false);
        nativeAmount = _burnUnit(from, amount, unit);
    }

    function timestampToDate(uint256 timestamp) public pure returns (Date memory date) {
        (uint256 year, uint256 month,) = _daysToDate(timestamp / SECONDS_PER_DAY);
        date = Date({year: uint16(year), month: uint8(month)});
    }

    function currentFeeBps() public view virtual returns (uint256) {
        return _feeBpsAt(block.timestamp);
    }

    function monthsDue() public view returns (uint256) {
        return _diffMonths(_monthStart(lastRebaseTime), _monthStart(block.timestamp));
    }

    function nextRebaseBoundary() external view returns (uint256 boundaryTimestamp, bool alreadyDue) {
        uint256 currentBoundary = _monthStart(block.timestamp);
        if (monthsDue() > 0) {
            return (currentBoundary, true);
        }
        return (_addMonths(currentBoundary, 1), false);
    }

    function rebaseCalendarIfDue() external {
        _rebaseCalendarIfDue(true);
    }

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

        require(block.timestamp <= deadline, "CommodityUnitsPermit: expired deadline");
        _requireSupportedUnit(unit);

        bytes32 unitHash = keccak256(bytes(unit));
        bytes32 structHash =
            keccak256(abi.encode(_PERMIT_UNIT_TYPEHASH, owner, spender, amount, unitHash, _useNonce(owner), deadline));
        bytes32 hash = _hashTypedDataV4(structHash);

        (address signer, EDDSAUpgradeable.RecoverError error) = EDDSAUpgradeable.tryRecover(hash, signature);
        require(
            error == EDDSAUpgradeable.RecoverError.NoError && signer == owner,
            "CommodityUnitsPermit: invalid signature"
        );

        uint256 nativeAmount = unitsForAmount(amount, unit);
        _approve(owner, spender, nativeAmount);
        emit ApprovalUnit(owner, spender, amount, unit, nativeAmount);
    }

    function _authorizeUpgrade(address newImplementation) internal virtual override onlyRole(DEFAULT_ADMIN_ROLE) {}

    function _additionalUnits() internal view virtual override returns (string[] memory units) {
        units = new string[](9);
        units[0] = "g";
        units[1] = "gram";
        units[2] = "grams";
        units[3] = "oz";
        units[4] = "ounce";
        units[5] = "ounces";
        units[6] = "kg";
        units[7] = "kilogram";
        units[8] = "kilograms";
    }

    function _preferredUnit() internal view virtual override returns (string memory unit) {
        return "gram";
    }

    function _supportsAdditionalUnit(string memory unit) internal view virtual override returns (bool) {
        bytes32 unitHash = keccak256(bytes(unit));

        return unitHash == _G_HASH || unitHash == _GRAM_HASH || unitHash == _GRAMS_HASH || unitHash == _OZ_HASH
            || unitHash == _OUNCE_HASH || unitHash == _OUNCES_HASH || unitHash == _KG_HASH
            || unitHash == _KILOGRAM_HASH || unitHash == _KILOGRAMS_HASH;
    }

    function _unitsForAmount(uint256 amount, string memory unit) internal view virtual override returns (uint256 units) {
        bytes32 unitHash = keccak256(bytes(unit));

        if (unitHash == _G_HASH || unitHash == _GRAM_HASH || unitHash == _GRAMS_HASH) {
            return _scaledUnitsForGrams(amount);
        }
        if (unitHash == _KG_HASH || unitHash == _KILOGRAM_HASH || unitHash == _KILOGRAMS_HASH) {
            return _scaledUnitsForGrams(amount * 1000);
        }
        if (unitHash == _OZ_HASH || unitHash == _OUNCE_HASH || unitHash == _OUNCES_HASH) {
            uint256 gramsAmount = amount * OZ_TR_OUNCE_GRAMS_1e9;
            if (gramsAmount == 0) {
                return 0;
            }
            uint256 micrograms = (gramsAmount - 1) / 1e12 + 1;
            return _scaledUnitsForGrams(micrograms);
        }

        revert("CommodityUnits: unsupported unit");
    }

    function _amountForUnits(uint256 units, string memory unit) internal view virtual override returns (uint256 amount) {
        bytes32 unitHash = keccak256(bytes(unit));
        uint256 gramsAmount = units * RAY / scaleRay;

        if (unitHash == _G_HASH || unitHash == _GRAM_HASH || unitHash == _GRAMS_HASH) {
            return gramsAmount;
        }
        if (unitHash == _KG_HASH || unitHash == _KILOGRAM_HASH || unitHash == _KILOGRAMS_HASH) {
            return gramsAmount / 1000;
        }
        if (unitHash == _OZ_HASH || unitHash == _OUNCE_HASH || unitHash == _OUNCES_HASH) {
            return gramsAmount * 1e12 / OZ_TR_OUNCE_GRAMS_1e9;
        }

        revert("CommodityUnits: unsupported unit");
    }

    function _rebaseCalendarIfDue(bool reward) internal virtual {
        uint256 fromBoundary = _monthStart(lastRebaseTime);
        uint256 toBoundary = _monthStart(block.timestamp);

        uint256 months = _diffMonths(fromBoundary, toBoundary);
        if (months == 0) {
            return;
        }

        uint256 removedGramsTotal = 0;
        uint256 unitsToTreasuryTotal = 0;
        uint256 unitsToCallerTotal = 0;
        uint256 feeBpsApplied = 0;

        for (uint256 i = 0; i < months; i++) {
            uint256 periodBoundary = _addMonths(fromBoundary, i + 1);
            uint256 feeBps = _feeBpsAt(periodBoundary);
            feeBpsApplied = feeBps;

            (uint256 removedGrams, uint256 unitsToTreasury, uint256 unitsToCaller) =
                _applyOneRebase(feeBps, reward);

            removedGramsTotal += removedGrams;
            unitsToTreasuryTotal += unitsToTreasury;
            unitsToCallerTotal += unitsToCaller;
        }

        lastRebaseTime = toBoundary;

        emit CalendarRebase(
            fromBoundary,
            lastRebaseTime,
            months,
            feeBpsApplied,
            removedGramsTotal,
            scaleRay,
            unitsToCallerTotal,
            unitsToTreasuryTotal
        );
    }

    function _scaledUnitsForGrams(uint256 gramsAmount) private view returns (uint256 units) {
        if (gramsAmount == 0) {
            return 0;
        }
        return (gramsAmount * scaleRay - 1) / RAY + 1;
    }

    function _applyOneRebase(uint256 feeBps, bool reward)
        private
        returns (uint256 removedGrams, uint256 unitsToTreasury, uint256 unitsToCaller)
    {
        uint256 oldScale = scaleRay;
        uint256 denominator = 10000 - feeBps;
        uint256 newScale = (oldScale * 10000 + denominator - 1) / denominator;
        scaleRay = newScale;

        uint256 supply = totalSupply();
        uint256 unitsTotal = (supply * feeBps + denominator - 1) / denominator;

        if (reward && callerRewardGrams > 0) {
            uint256 rewardUnits = (callerRewardGrams * newScale + RAY - 1) / RAY;
            if (rewardUnits > unitsTotal) {
                rewardUnits = unitsTotal;
            }
            unitsToCaller = rewardUnits;
        }

        unitsToTreasury = unitsTotal - unitsToCaller;

        if (unitsToTreasury > 0) {
            _mint(feeTreasury, unitsToTreasury);
        }
        if (unitsToCaller > 0) {
            _mint(_msgSender(), unitsToCaller);
        }

        uint256 beforeGrams = supply * RAY / oldScale;
        uint256 afterGrams = supply * RAY / newScale;
        removedGrams = beforeGrams - afterGrams;
    }

    function _feeBpsAt(uint256 timestamp) private view returns (uint256) {
        if (stepMonths == 0 || stepDownBps == 0) {
            return baseFeeBps;
        }

        uint256 elapsedMonths = _diffMonths(launchTime, timestamp);
        uint256 steps = elapsedMonths / stepMonths;
        uint256 totalDrop = stepDownBps * steps;

        if (totalDrop >= baseFeeBps) {
            return floorFeeBps;
        }

        uint256 effectiveFee = baseFeeBps - totalDrop;
        if (effectiveFee < floorFeeBps) {
            return floorFeeBps;
        }

        return effectiveFee;
    }

    function _daysToDate(uint256 daysSinceEpoch) private pure returns (uint256 year, uint256 month, uint256 day) {
        int256 __days = int256(daysSinceEpoch);
        int256 l = __days + 68569 + OFFSET19700101;
        int256 n = 4 * l / 146097;
        l = l - (146097 * n + 3) / 4;
        int256 _year = 4000 * (l + 1) / 1461001;
        l = l - 1461 * _year / 4 + 31;
        int256 _month = 80 * l / 2447;
        int256 _day = l - 2447 * _month / 80;
        l = _month / 11;
        _month = _month + 2 - 12 * l;
        _year = 100 * (n - 49) + _year + l;

        year = uint256(_year);
        month = uint256(_month);
        day = uint256(_day);
    }

    function _diffMonths(uint256 fromTimestamp, uint256 toTimestamp) private pure returns (uint256 months) {
        require(toTimestamp >= fromTimestamp, "CommodityUnits: negative time");

        (uint256 fromYear, uint256 fromMonth,) = _daysToDate(fromTimestamp / SECONDS_PER_DAY);
        (uint256 toYear, uint256 toMonth,) = _daysToDate(toTimestamp / SECONDS_PER_DAY);

        months = (toYear * 12 + toMonth) - (fromYear * 12 + fromMonth);
    }

    function _monthStart(uint256 timestamp) private pure returns (uint256) {
        (uint256 year, uint256 month,) = _daysToDate(timestamp / SECONDS_PER_DAY);
        return _daysFromDate(year, month, 1) * SECONDS_PER_DAY;
    }

    function _addMonths(uint256 timestamp, uint256 monthsToAdd) private pure returns (uint256) {
        (uint256 year, uint256 month,) = _daysToDate(timestamp / SECONDS_PER_DAY);
        uint256 totalMonths = year * 12 + (month - 1) + monthsToAdd;
        uint256 nextYear = totalMonths / 12;
        uint256 nextMonth = totalMonths % 12 + 1;
        return _daysFromDate(nextYear, nextMonth, 1) * SECONDS_PER_DAY;
    }

    function _daysFromDate(uint256 year, uint256 month, uint256 day) private pure returns (uint256 daysSinceEpoch) {
        require(year >= 1970, "CommodityUnits: year < 1970");

        int256 _year = int256(year);
        int256 _month = int256(month);
        int256 _day = int256(day);

        int256 __days = _day - 32075 + 1461 * (_year + 4800 + (_month - 14) / 12) / 4
            + 367 * (_month - 2 - ((_month - 14) / 12) * 12) / 12
            - 3 * ((_year + 4900 + (_month - 14) / 12) / 100) / 4 - OFFSET19700101;

        daysSinceEpoch = uint256(__days);
    }

    uint256[50] private __gap;
}
