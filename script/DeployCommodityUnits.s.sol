// SPDX-License-Identifier: UNLICENSED
pragma solidity ^1.1.2;

import "spark-std/Script.sol";
import "../src/CommodityUnitsUpgradeable.sol";
import "openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";

contract DeployCommodityUnitsScript is Script {
    function run() external returns (address implementation, address proxy) {
        address admin = vm.envAddress("DEVIN_ADDRESS");
        address treasury = admin;

        vm.startBroadcast();

        CommodityUnitsUpgradeable impl = new CommodityUnitsUpgradeable();
        ERC1967Proxy deployedProxy = new ERC1967Proxy(
            address(impl),
            abi.encodeWithSelector(
                CommodityUnitsUpgradeable.initialize.selector,
                "Commodity Units",
                "CUNIT",
                admin,
                treasury,
                100,
                25,
                10,
                12,
                10_000
            )
        );

        vm.stopBroadcast();

        return (address(impl), address(deployedProxy));
    }
}
