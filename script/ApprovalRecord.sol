// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {CommonBase} from "forge-std/Base.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";

import {IMarketFactory} from "../src/interfaces/IMarketFactory.sol";

/// @notice 바꾸기로 한 변경 하나
struct Approval {
    // 사람이 읽을 내용
    string summary;
    string reason;
    // 팩토리에 실행할 호출
    bytes change;
}

/// @notice 승인 기록 읽기. 서명할 값을 대조할 때 기준
/// @dev ProposeChange 가 만든 데이터를 쓰지 않고 기록의 값으로 호출을 따로 만듦
abstract contract ApprovalRecord is CommonBase {
    error UnknownApproval(uint256 number);

    error UnknownKind(string kind);

    error EmptyReason(uint256 number);

    function _approvalsPath() internal view returns (string memory) {
        return string.concat("deployments/", vm.toString(block.chainid), "-approvals.json");
    }

    function _readApproval(string memory json, uint256 number) internal view returns (Approval memory a) {
        string memory key = string.concat("$['", vm.toString(number), "']");
        require(vm.keyExistsJson(json, key), UnknownApproval(number));

        a.reason = vm.parseJsonString(json, string.concat(key, ".reason"));
        require(bytes(a.reason).length != 0, EmptyReason(number));

        string memory kind = vm.parseJsonString(json, string.concat(key, ".kind"));
        string memory valueKey = string.concat(key, ".value");
        if (_equal(kind, "oracle")) {
            address oracle = vm.parseJsonAddress(json, valueKey);
            a.change = abi.encodeCall(IMarketFactory.enableOracle, (oracle));
            a.summary = string.concat("enableOracle ", vm.toString(oracle));
        } else if (_equal(kind, "irm")) {
            address irm = vm.parseJsonAddress(json, valueKey);
            a.change = abi.encodeCall(IMarketFactory.enableIrm, (irm));
            a.summary = string.concat("enableIrm ", vm.toString(irm));
        } else if (_equal(kind, "lltv")) {
            uint256 lltv = vm.parseJsonUint(json, valueKey);
            a.change = abi.encodeCall(IMarketFactory.enableLltv, (lltv));
            a.summary = string.concat("enableLltv ", vm.toString(lltv));
        } else if (_equal(kind, "accept")) {
            a.change = abi.encodeCall(Ownable2Step.acceptOwnership, ());
            a.summary = "acceptOwnership";
        } else {
            revert UnknownKind(kind);
        }
    }

    function _equal(string memory a, string memory b) internal pure returns (bool) {
        return keccak256(bytes(a)) == keccak256(bytes(b));
    }
}
