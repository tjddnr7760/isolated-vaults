// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

import {Approval} from "../../../script/ApprovalRecord.sol";
import {CheckSigningBase} from "../../../script/CheckSigning.s.sol";
import {SigningHash} from "../../../script/SafeHash.sol";
import {ISafe} from "../../../script/interfaces/ISafe.sol";
import {OwnedByTimelockTest} from "../../OwnedByTimelockTest.sol";

interface ISafeDomain {
    function domainSeparator() external view returns (bytes32);
}

/// @notice [002 SP-002] 서명 대조. 주석의 T 번호는 스펙의 test tree 번호
/// @dev 서명 요청의 hash 는 모두 실제 Safe 컨트랙트가 계산한 값
contract CheckSigningTest is OwnedByTimelockTest, CheckSigningBase {
    // Safe 트랜잭션에서 공격자가 바꿀 수 있는 값
    struct Request {
        ISafe safe;
        address to;
        bytes data;
        uint8 operation;
        uint256 gasPrice;
        address refundReceiver;
        uint256 nonce;
    }

    Approval internal approval;

    function setUp() public override {
        super.setUp();
        string memory json = string.concat(
            '{"2":{"kind":"oracle","value":"', vm.toString(newOracle), '","reason":"add bitcoin collateral"}}'
        );
        approval = _readApproval(json, 2);
    }

    /* 외부 호출로 감싼 스크립트 함수 */

    function checkChange(bytes32 requested) external view returns (string memory) {
        return _checkChange(gov.proposerSafe, address(gov.timelock), address(FACTORY), approval, requested);
    }

    function checkCancel(bytes32 id, bytes32 requested) external view returns (string memory) {
        return _checkCancel(gov.cancellerSafe, address(gov.timelock), id, requested);
    }

    /* 같은 내용 */

    /// @dev T1.1.1
    function test_CheckChange_ReportsApprovedChange() public view {
        // when
        string memory report = this.checkChange(_hash(_changeRequest()));

        // then
        assertTrue(vm.contains(report, string.concat("enableOracle ", vm.toString(newOracle))));
        assertTrue(vm.contains(report, "add bitcoin collateral"));
        assertTrue(vm.contains(report, vm.toString(address(gov.proposerSafe))));
        assertTrue(vm.contains(report, string.concat("nonce: ", vm.toString(gov.proposerSafe.nonce()), "\n")));
    }

    /// @dev T1.1.2
    function test_CheckCancel_ReportsOperationId() public {
        // given
        bytes32 id = _schedule(_enableOracle(newOracle));

        // when
        string memory report = this.checkCancel(id, _hash(_cancelRequest(id)));

        // then
        assertTrue(vm.contains(report, vm.toString(id)));
        assertTrue(vm.contains(report, vm.toString(address(gov.cancellerSafe))));
    }

    /// @dev T1.1.3
    function test_CheckChange_PassedHashCanBeSignedAndScheduled() public {
        // given
        Request memory r = _changeRequest();
        bytes32 safeTxHash = _hash(r);
        this.checkChange(safeTxHash);

        // when
        bytes memory signatures;
        for (uint256 i; i < 2; ++i) {
            (uint8 v, bytes32 rr, bytes32 s) = vm.sign(proposerKeys[i], safeTxHash);
            signatures = abi.encodePacked(signatures, rr, s, v);
        }
        (bool ok,) = _submit(r.safe, r.to, r.data, signatures);

        // then
        assertTrue(ok);
        assertTrue(gov.timelock.isOperationPending(_operationId(address(FACTORY), _enableOracle(newOracle))));
    }

    /// @dev T1.2.1
    function test_CheckChange_ReportsHashesForWalletScreen() public view {
        // given
        Request memory r = _changeRequest();
        bytes32 safeTxHash = _hash(r);
        SigningHash memory h = _signingHash(address(r.safe), r.to, r.data, r.nonce);

        // when
        string memory report = this.checkChange(safeTxHash);

        // then
        assertEq(h.domainHash, ISafeDomain(address(r.safe)).domainSeparator());
        assertEq(keccak256(abi.encodePacked(hex"1901", h.domainHash, h.messageHash)), safeTxHash);
        assertTrue(vm.contains(report, string.concat("domain hash: ", vm.toString(h.domainHash))));
        assertTrue(vm.contains(report, string.concat("message hash: ", vm.toString(h.messageHash))));
        assertTrue(vm.contains(report, string.concat("SafeTxHash: ", vm.toString(safeTxHash))));
    }

    /* 내용 바꾸기 */

    /// @dev T2.1.1
    function test_Attack_SignDifferentOracle_Blocked() public {
        Request memory r = _changeRequest();
        r.data = _scheduleData(address(FACTORY), _enableOracle(OTHER));
        _assertChangeRejected(r);
    }

    /// @dev T2.1.2
    function test_Attack_SignDelegatecall_Blocked() public {
        Request memory r = _changeRequest();
        r.operation = 1;
        _assertChangeRejected(r);
    }

    /// @dev T2.1.3
    function test_Attack_SignGasRefund_Blocked() public {
        Request memory r = _changeRequest();
        r.gasPrice = 1 ether;
        r.refundReceiver = OTHER;
        _assertChangeRejected(r);
    }

    /// @dev T2.1.4
    function test_Attack_SignDifferentTarget_Blocked() public {
        Request memory r = _changeRequest();
        r.to = OTHER;
        _assertChangeRejected(r);
    }

    /// @dev T2.1.5
    function test_Attack_SignOwnerSwapAsCancel_Blocked() public {
        // given
        bytes32 id = _schedule(_enableOracle(newOracle));
        Request memory r = _cancelRequest(id);
        bytes32 computed = _hash(r);
        r.to = address(gov.cancellerSafe);
        r.data = abi.encodeCall(ISafe.swapOwner, (address(1), gov.cancellers[0], OTHER));
        bytes32 requested = _hash(r);

        // when, then
        vm.expectRevert(abi.encodeWithSelector(HashMismatch.selector, computed, requested));
        this.checkCancel(id, requested);
    }

    /* 다른 곳의 hash */

    /// @dev T2.2.1
    function test_CheckChange_RevertWhen_OtherSafe() public {
        Request memory r = _changeRequest();
        r.safe = gov.cancellerSafe;
        _assertChangeRejected(r);
    }

    /// @dev T2.2.2
    function test_CheckChange_RevertWhen_OtherChain() public {
        // given
        bytes32 computed = _hash(_changeRequest());
        uint256 chainId = block.chainid;
        vm.chainId(1);
        bytes32 requested = _hash(_changeRequest());
        vm.chainId(chainId);

        // when, then
        vm.expectRevert(abi.encodeWithSelector(HashMismatch.selector, computed, requested));
        this.checkChange(requested);
    }

    /* nonce */

    /// @dev T3.1.1
    function test_CheckChange_RevertWhen_AlreadySubmitted() public {
        // given
        bytes32 used = _hash(_changeRequest());
        _schedule(_enableOracle(newOracle));

        // when, then
        vm.expectRevert(abi.encodeWithSelector(HashMismatch.selector, _hash(_changeRequest()), used));
        this.checkChange(used);
    }

    /// @dev T3.1.2
    function test_CheckChange_RevertWhen_NextNonce() public {
        Request memory r = _changeRequest();
        ++r.nonce;
        _assertChangeRejected(r);
    }

    /* 도우미 */

    function _changeRequest() internal view returns (Request memory r) {
        r.safe = gov.proposerSafe;
        r.to = address(gov.timelock);
        r.data = _scheduleData(address(FACTORY), _enableOracle(newOracle));
        r.nonce = r.safe.nonce();
    }

    function _cancelRequest(bytes32 id) internal view returns (Request memory r) {
        r.safe = gov.cancellerSafe;
        r.to = address(gov.timelock);
        r.data = abi.encodeCall(TimelockController.cancel, (id));
        r.nonce = r.safe.nonce();
    }

    function _hash(Request memory r) internal view returns (bytes32) {
        return r.safe
            .getTransactionHash(r.to, 0, r.data, r.operation, 0, 0, r.gasPrice, address(0), r.refundReceiver, r.nonce);
    }

    function _assertChangeRejected(Request memory r) internal {
        // given
        bytes32 computed = _hash(_changeRequest());
        bytes32 requested = _hash(r);
        assertNotEq(computed, requested);

        // when, then
        vm.expectRevert(abi.encodeWithSelector(HashMismatch.selector, computed, requested));
        this.checkChange(requested);
    }
}
