// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

/// @notice 신청용 Safe 가 타임락에 보낼 데이터. 스크립트와 포크 테스트가 같이 씀
/// @dev 신청 하나에 변경 하나. 취소할 때 다른 변경까지 취소되지 않게 함
abstract contract ChangeBase {
    uint256 internal constant CHANGE_DELAY = 48 hours;

    /// @param target 바꿀 컨트랙트
    /// @param change target 에 실행할 호출
    function _scheduleData(address target, bytes memory change) internal pure returns (bytes memory) {
        return abi.encodeCall(TimelockController.schedule, (target, 0, change, 0, 0, CHANGE_DELAY));
    }

    /// @notice 신청 번호. 취소할 때 사용
    function _operationId(address target, bytes memory change) internal pure returns (bytes32) {
        return keccak256(abi.encode(target, uint256(0), change, bytes32(0), bytes32(0)));
    }
}
