// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";

import {Approval, ApprovalRecord} from "../../../script/ApprovalRecord.sol";

/// @notice [002 SP-001] 승인 기록. 주석의 T 번호는 스펙의 test tree 번호
contract ApprovalRecordTest is Test, ApprovalRecord {
    address internal constant ORACLE = 0x91B0e9103eafAF5345ccF6f89EED67C9D7a35411;
    address internal constant IRM = 0x029dD0e027C269A74738459b0b12e97b4BAC4895;

    string internal constant RECORD =
        '{"1":{"kind":"accept","reason":"r1"},"2":{"kind":"oracle","value":"0x91B0e9103eafAF5345ccF6f89EED67C9D7a35411","reason":"r2"},"3":{"kind":"irm","value":"0x029dD0e027C269A74738459b0b12e97b4BAC4895","reason":"r3"},"4":{"kind":"lltv","value":"915000000000000000","reason":"r4"},"5":{"kind":"owner","value":"0x029dD0e027C269A74738459b0b12e97b4BAC4895","reason":"r5"},"6":{"kind":"accept","reason":""}}';

    function readApproval(uint256 number) external view returns (Approval memory) {
        return _readApproval(RECORD, number);
    }

    /// @dev T1.1.1
    function test_Read_OracleIrmLltv() public view {
        _assertApproval(2, abi.encodeWithSignature("enableOracle(address)", ORACLE), "r2");
        _assertApproval(3, abi.encodeWithSignature("enableIrm(address)", IRM), "r3");
        _assertApproval(4, abi.encodeWithSignature("enableLltv(uint256)", 0.915e18), "r4");
    }

    /// @dev T1.1.2
    function test_Read_Accept() public view {
        _assertApproval(1, abi.encodeWithSignature("acceptOwnership()"), "r1");
    }

    /// @dev T2.1.1
    function test_Read_RevertWhen_UnknownNumber() public {
        vm.expectRevert(abi.encodeWithSelector(UnknownApproval.selector, 7));
        this.readApproval(7);
    }

    /// @dev T2.1.2
    function test_Read_RevertWhen_UnknownKind() public {
        vm.expectRevert(abi.encodeWithSelector(UnknownKind.selector, "owner"));
        this.readApproval(5);
    }

    /// @dev T2.1.3
    function test_Read_RevertWhen_EmptyReason() public {
        vm.expectRevert(abi.encodeWithSelector(EmptyReason.selector, 6));
        this.readApproval(6);
    }

    function _assertApproval(uint256 number, bytes memory change, string memory reason) internal view {
        Approval memory a = _readApproval(RECORD, number);
        assertEq(a.change, change);
        assertEq(a.reason, reason);
    }
}
