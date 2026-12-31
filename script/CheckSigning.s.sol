// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";

import {Approval, ApprovalRecord} from "./ApprovalRecord.sol";
import {ChangeBase} from "./ChangeBase.sol";
import {SafeHash, SigningHash} from "./SafeHash.sol";
import {ISafe} from "./interfaces/ISafe.sol";

/// @notice 서명 대조. 스크립트와 포크 테스트가 같이 씀
abstract contract CheckSigningBase is ApprovalRecord, ChangeBase, SafeHash {
    /// @notice 서명하면 안 되는 요청
    error HashMismatch(bytes32 computed, bytes32 requested);

    /// @param requested 서명 요청의 SafeTxHash
    /// @return report 지갑 기기의 화면과 비교할 내용
    function _checkChange(ISafe proposerSafe, address timelock, address factory, Approval memory a, bytes32 requested)
        internal
        view
        returns (string memory report)
    {
        report = string.concat("change: ", a.summary, "\nreason: ", a.reason, "\n");
        report = string.concat(report, _checkHash(proposerSafe, timelock, _scheduleData(factory, a.change), requested));
    }

    /// @param id 취소할 타임락 신청 번호
    function _checkCancel(ISafe cancellerSafe, address timelock, bytes32 id, bytes32 requested)
        internal
        view
        returns (string memory report)
    {
        report = string.concat("cancel: ", vm.toString(id), "\n");
        report = string.concat(
            report, _checkHash(cancellerSafe, timelock, abi.encodeCall(TimelockController.cancel, (id)), requested)
        );
    }

    function _checkHash(ISafe safe, address to, bytes memory data, bytes32 requested)
        internal
        view
        returns (string memory)
    {
        uint256 nonce = safe.nonce();
        SigningHash memory h = _signingHash(address(safe), to, data, nonce);
        require(h.safeTxHash == requested, HashMismatch(h.safeTxHash, requested));

        return string.concat(
            "safe: ",
            vm.toString(address(safe)),
            "\nnonce: ",
            vm.toString(nonce),
            "\ndomain hash: ",
            vm.toString(h.domainHash),
            "\nmessage hash: ",
            vm.toString(h.messageHash),
            "\nSafeTxHash: ",
            vm.toString(h.safeTxHash)
        );
    }
}

/// @notice 서명하기 전에 서명할 hash 가 승인 기록과 맞는지 확인
/// @dev 서명 키를 받지 않고 트랜잭션도 보내지 않음. 통과해도 지갑 기기의 화면과 한 번
/// 더 비교
contract CheckSigning is Script, CheckSigningBase {
    /// @param number 승인 기록의 번호
    function change(uint256 number, bytes32 safeTxHash) external view {
        string memory deployment = vm.readFile(string.concat("deployments/", vm.toString(block.chainid), ".json"));
        string memory governance = _governanceJson();
        _print(
            _checkChange(
                ISafe(vm.parseJsonAddress(governance, ".proposerSafe")),
                vm.parseJsonAddress(governance, ".timelock"),
                vm.parseJsonAddress(deployment, ".factory"),
                _readApproval(vm.readFile(_approvalsPath()), number),
                safeTxHash
            )
        );
    }

    /// @param id 취소할 타임락 신청 번호
    function cancel(bytes32 id, bytes32 safeTxHash) external view {
        string memory governance = _governanceJson();
        _print(
            _checkCancel(
                ISafe(vm.parseJsonAddress(governance, ".cancellerSafe")),
                vm.parseJsonAddress(governance, ".timelock"),
                id,
                safeTxHash
            )
        );
    }

    function _governanceJson() internal view returns (string memory) {
        return vm.readFile(string.concat("deployments/", vm.toString(block.chainid), "-governance.json"));
    }

    function _print(string memory report) internal pure {
        console.log("OK. Sign only if the wallet screen shows the same hash");
        console.log(report);
    }
}
