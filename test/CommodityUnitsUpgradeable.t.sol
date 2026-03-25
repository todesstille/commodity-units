// SPDX-License-Identifier: UNLICENSED
pragma solidity ^1.1.2;

import "spark-std/Test.sol";
import "../src/CommodityUnitsUpgradeable.sol";
import "openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";

contract CommodityUnitsUpgradeableHarness is CommodityUnitsUpgradeable {
    function mintForTest(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function mintUnitForTest(address to, uint256 amount, string memory unit) external returns (uint256 nativeAmount) {
        return _mintUnit(to, amount, unit);
    }

    function burnUnitForTest(address from, uint256 amount, string memory unit) external returns (uint256 nativeAmount) {
        return _burnUnit(from, amount, unit);
    }
}

contract CommodityUnitsUpgradeableTest is Test {
    CommodityUnitsUpgradeableHarness private token;

    address private admin;
    address private holder;
    address private spender;
    address private minter;
    address private redeemer;

    function setUp() public {
        admin = makeAddr("admin");
        holder = makeAddr("holder");
        spender = makeAddr("spender");
        minter = makeAddr("minter");
        redeemer = makeAddr("redeemer");

        CommodityUnitsUpgradeableHarness implementation = new CommodityUnitsUpgradeableHarness();
        ERC1967Proxy proxy = new ERC1967Proxy(
            address(implementation),
            abi.encodeWithSelector(
                CommodityUnitsUpgradeable.initialize.selector, "Commodity Units", "CUNIT", admin
            )
        );
        token = CommodityUnitsUpgradeableHarness(address(proxy));
    }

    function testInitializerSetsAdminOnly() public {
        assertTrue(token.hasRole(token.DEFAULT_ADMIN_ROLE(), admin));
        assertFalse(token.hasRole(token.MINTER_ROLE(), admin));
        assertFalse(token.hasRole(token.REDEEMER_ROLE(), admin));
        assertEq(token.name(), "Commodity Units");
        assertEq(token.symbol(), "CUNIT");
        assertEq(token.decimals(), 6);
    }

    function testAdminCanManageMinterAndRedeemerRoles() public {
        vm.prank(admin);
        token.addMinter(minter);
        assertTrue(token.hasRole(token.MINTER_ROLE(), minter));

        vm.prank(admin);
        token.addRedeemer(redeemer);
        assertTrue(token.hasRole(token.REDEEMER_ROLE(), redeemer));

        vm.prank(admin);
        token.removeMinter(minter);
        assertFalse(token.hasRole(token.MINTER_ROLE(), minter));

        vm.prank(admin);
        token.removeRedeemer(redeemer);
        assertFalse(token.hasRole(token.REDEEMER_ROLE(), redeemer));
    }

    function testNonAdminCannotManageRoles() public {
        vm.prank(holder);
        vm.expectRevert();
        token.addMinter(minter);

        vm.prank(holder);
        vm.expectRevert();
        token.addRedeemer(redeemer);
    }

    function testSupportsHistoricalUnits() public {
        assertTrue(token.supportsUnit("units"));
        assertTrue(token.supportsUnit("g"));
        assertTrue(token.supportsUnit("gram"));
        assertTrue(token.supportsUnit("grams"));
        assertTrue(token.supportsUnit("oz"));
        assertTrue(token.supportsUnit("ounce"));
        assertTrue(token.supportsUnit("ounces"));
        assertTrue(token.supportsUnit("kg"));
        assertTrue(token.supportsUnit("kilogram"));
        assertTrue(token.supportsUnit("kilograms"));
        assertFalse(token.supportsUnit("stone"));
    }

    function testFixedRateConversions() public {
        token.mintForTest(holder, 987_654_321);

        assertEq(token.amountForUnits(41, "units"), 41);
        assertEq(token.unitsForAmount(41, "units"), 41);

        assertEq(token.amountForUnits(11, "g"), 11);
        assertEq(token.unitsForAmount(11, "g"), 11);

        assertEq(token.amountForUnits(4_999, "kg"), 4);
        assertEq(token.unitsForAmount(7, "kg"), 7_000);

        assertEq(token.amountForUnits(155_517_383, "oz"), 4_999_999_967);
        assertEq(token.unitsForAmount(1_999_999, "oz"), 62_207);
        assertEq(token.unitsForAmount(2_000_001, "oz"), 62_207);

        assertEq(token.balanceOfUnit(holder, "g"), 987_654_321);
        assertEq(token.balanceOfUnit(holder, "kg"), 987_654);
        assertEq(token.balanceOfUnit(holder, "oz"), 31_753_823_771);
    }

    function testMintAndBurnUnitHelpersUseStableConversion() public {
        uint256 mintedNative = token.mintUnitForTest(holder, 3_333_333, "kg");
        assertEq(mintedNative, 3_333_333_000);
        assertEq(token.balanceOf(holder), 3_333_333_000);

        uint256 burnedNative = token.burnUnitForTest(holder, 1_234_567, "g");
        assertEq(burnedNative, 1_234_567);
        assertEq(token.balanceOf(holder), 3_332_098_433);
    }

    function testAllowanceViewRemainsCanonicalAlias() public {
        token.mintForTest(holder, 100_000_000);

        vm.prank(holder);
        token.approve(spender, 12_345_678);

        assertEq(token.allowanceUnit(holder, spender, "g"), 12_345_678);
        assertEq(token.allowanceUnit(holder, spender, "kg"), 12_345);
        assertEq(token.allowanceUnit(holder, spender, "units"), 12_345_678);
    }

    function testMinterCanMintInAnySupportedUnit() public {
        vm.prank(admin);
        token.addMinter(minter);

        vm.prank(minter);
        uint256 nativeFromKg = token.mint(holder, 7, "kg");
        assertEq(nativeFromKg, 7_000);
        assertEq(token.balanceOf(holder), 7_000);

        vm.prank(minter);
        uint256 nativeFromOz = token.mint(holder, 1_999_999, "oz");
        assertEq(nativeFromOz, 62_207);
        assertEq(token.balanceOf(holder), 69_207);
    }

    function testRedeemerCanBurnInAnySupportedUnit() public {
        token.mintForTest(holder, 100_000);

        vm.prank(admin);
        token.addRedeemer(redeemer);

        vm.prank(redeemer);
        uint256 nativeBurned = token.burn(holder, 25, "kg");
        assertEq(nativeBurned, 25_000);
        assertEq(token.balanceOf(holder), 75_000);

        vm.prank(redeemer);
        nativeBurned = token.burn(holder, 1_000, "g");
        assertEq(nativeBurned, 1_000);
        assertEq(token.balanceOf(holder), 74_000);
    }

    function testMintAndBurnRequireRoles() public {
        vm.expectRevert();
        token.mint(holder, 1, "g");

        token.mintForTest(holder, 1_000);

        vm.expectRevert();
        token.burn(holder, 1, "g");
    }
}
