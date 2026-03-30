// SPDX-License-Identifier: UNLICENSED
pragma solidity ^1.1.2;

import "spark-std/Script.sol";
import "../src/CommodityUnitsUpgradeable.sol";

contract GrantAndMintCommodityScript is Script {
    function run() external {
        address token = vm.envAddress("MAINNET_TEST_COMMODITY_TOKEN");
        address account = vm.envAddress("MAINNET_ADDRESS");

        vm.startBroadcast();
        CommodityUnitsUpgradeable(token).addMinter(account);
        CommodityUnitsUpgradeable(token).mint(account, 123456789, "g");
        vm.stopBroadcast();
    }
}
