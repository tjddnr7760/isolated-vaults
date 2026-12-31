// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";

import {IMarketFactory} from "../src/interfaces/IMarketFactory.sol";
import {ChangeBase} from "./ChangeBase.sol";

/// @notice 오라클, 금리 모델, LLTV 승인을 신청할 데이터 만들기
/// @dev 데이터만 출력하고 트랜잭션은 보내지 않음. 서명은 신청용 Safe 의 서명자가 함
contract ProposeChange is Script, ChangeBase {
    function oracle(address value) external view returns (bytes memory) {
        return _propose(abi.encodeCall(IMarketFactory.enableOracle, (value)));
    }

    function irm(address value) external view returns (bytes memory) {
        return _propose(abi.encodeCall(IMarketFactory.enableIrm, (value)));
    }

    function lltv(uint256 value) external view returns (bytes memory) {
        return _propose(abi.encodeCall(IMarketFactory.enableLltv, (value)));
    }

    function _propose(bytes memory change) internal view returns (bytes memory data) {
        string memory prefix = string.concat("deployments/", vm.toString(block.chainid));
        address factory = vm.parseJsonAddress(vm.readFile(string.concat(prefix, ".json")), ".factory");
        address timelock = vm.parseJsonAddress(vm.readFile(string.concat(prefix, "-governance.json")), ".timelock");
        data = _scheduleData(factory, change);

        console.log("to (timelock):", timelock);
        console.log("data:");
        console.logBytes(data);
        console.log("operation id:");
        console.logBytes32(_operationId(factory, change));
    }
}
