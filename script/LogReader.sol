// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {CommonBase} from "forge-std/Base.sol";
import {Vm} from "forge-std/Vm.sol";

struct ChainLog {
    bytes32[] topics;
    bytes data;
}

/// @notice 컨트랙트 하나의 이벤트를 구간으로 나눠 읽기
/// @dev 검사와 분리. vm.eth_getLogs 는 테스트 안에서 생긴 이벤트를 읽지 못함
abstract contract LogReader is CommonBase {
    // 공개 RPC 가 한 번에 허용하는 블록 수
    uint256 internal constant LOG_RANGE = 50_000;

    /// @notice 읽지 못한 블록 구간
    error LogRangeUnreadable(uint256 fromBlock, uint256 toBlock);

    /// @dev 한 구간이라도 읽지 못하면 revert
    function _readLogs(address target, uint256 fromBlock, uint256 toBlock) internal returns (ChainLog[] memory logs) {
        for (uint256 start = fromBlock; start <= toBlock; start += LOG_RANGE) {
            uint256 end = start + LOG_RANGE - 1 < toBlock ? start + LOG_RANGE - 1 : toBlock;
            (bool ok, ChainLog[] memory part) = _fetchLogs(target, start, end);
            require(ok, LogRangeUnreadable(start, end));
            logs = _concat(logs, part);
        }
    }

    function _fetchLogs(address target, uint256 fromBlock, uint256 toBlock)
        internal
        virtual
        returns (bool ok, ChainLog[] memory logs)
    {
        try vm.eth_getLogs(fromBlock, toBlock, target, new bytes32[](0)) returns (Vm.EthGetLogs[] memory found) {
            logs = new ChainLog[](found.length);
            for (uint256 i; i < found.length; ++i) {
                logs[i] = ChainLog({topics: found[i].topics, data: found[i].data});
            }
            ok = true;
        } catch {}
    }

    function _concat(ChainLog[] memory a, ChainLog[] memory b) internal pure returns (ChainLog[] memory all) {
        all = new ChainLog[](a.length + b.length);
        for (uint256 i; i < a.length; ++i) {
            all[i] = a[i];
        }
        for (uint256 i; i < b.length; ++i) {
            all[a.length + i] = b[i];
        }
    }
}
