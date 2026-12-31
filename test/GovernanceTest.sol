// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";

import {Governance, GovernanceBase} from "../script/GovernanceBase.sol";
import {ChainLog} from "../script/LogReader.sol";
import {ISafe} from "../script/interfaces/ISafe.sol";
import {MarketFactory} from "../src/MarketFactory.sol";
import {AggregatorV3Interface} from "../src/interfaces/AggregatorV3Interface.sol";

/// @notice 권한 구조 테스트 공통 바탕. Sepolia 를 복제해 실제 Safe 와 MarketFactory 사용
abstract contract GovernanceTest is Test, GovernanceBase {
    // 옛 블록을 읽을 수 있는 공개 RPC. 접속하지 못하면 테스트 실패
    string internal constant ARCHIVE_RPC = "https://sepolia.gateway.tenderly.co";
    // 관리자를 넘기기 전의 블록
    uint256 internal constant FORK_BLOCK = 12_447_000;

    MarketFactory internal constant FACTORY = MarketFactory(0x1B79C6DA9564c0cD3E75901C9E60773033EFcAfa);

    address internal DEPLOYER;
    address internal OTHER = makeAddr("other");

    // 주소 오름차순. Safe 는 서명을 이 순서로 받음
    uint256[] internal proposerKeys;
    uint256[] internal cancellerKeys;

    Governance internal gov;

    function setUp() public virtual {
        vm.createSelectFork(ARCHIVE_RPC, FORK_BLOCK);
        DEPLOYER = FACTORY.owner();
        proposerKeys = _signers("proposer");
        cancellerKeys = _signers("canceller");

        // 배포 이벤트를 권한 구조 검사에 넣기 위해 기록
        vm.recordLogs();
        vm.startPrank(DEPLOYER);
        gov = _deployGovernance(_addresses(proposerKeys), _addresses(cancellerKeys), DEPLOYER);
        vm.stopPrank();
    }

    /* 도우미 */

    function _signers(string memory name) internal returns (uint256[] memory keys) {
        keys = new uint256[](SAFE_OWNERS);
        for (uint256 i; i < SAFE_OWNERS; ++i) {
            (, uint256 key) = makeAddrAndKey(string.concat(name, vm.toString(i)));
            uint256 j = i;
            for (; j > 0 && vm.addr(keys[j - 1]) > vm.addr(key); --j) {
                keys[j] = keys[j - 1];
            }
            keys[j] = key;
        }
    }

    function _addresses(uint256[] memory keys) internal pure returns (address[] memory all) {
        all = new address[](keys.length);
        for (uint256 i; i < keys.length; ++i) {
            all[i] = vm.addr(keys[i]);
        }
    }

    /// @dev 테스트에서 생긴 이벤트 중 target 이 낸 것. 부를 때마다 기록이 비워짐
    function _recordedLogs(address target) internal returns (ChainLog[] memory logs) {
        Vm.Log[] memory all = vm.getRecordedLogs();
        for (uint256 i; i < all.length; ++i) {
            if (all[i].emitter != target) continue;
            ChainLog[] memory one = new ChainLog[](1);
            one[0] = ChainLog({topics: all[i].topics, data: all[i].data});
            logs = _concat(logs, one);
        }
    }

    function _two(uint256[] storage keys) internal view returns (uint256[] memory two) {
        two = new uint256[](2);
        (two[0], two[1]) = (keys[0], keys[1]);
    }

    /// @dev keys 로 서명해 Safe 트랜잭션 실행
    function _safeCall(ISafe safe, uint256[] memory keys, address to, bytes memory data)
        internal
        returns (bool ok, bytes memory result)
    {
        return _submit(safe, to, data, _sign(safe, keys, to, data));
    }

    function _sign(ISafe safe, uint256[] memory keys, address to, bytes memory data)
        internal
        view
        returns (bytes memory signatures)
    {
        bytes32 txHash = _safeTxHash(safe, to, data);
        for (uint256 i; i < keys.length; ++i) {
            (uint8 v, bytes32 r, bytes32 s) = vm.sign(keys[i], txHash);
            signatures = abi.encodePacked(signatures, r, s, v);
        }
    }

    function _safeTxHash(ISafe safe, address to, bytes memory data) internal view returns (bytes32) {
        uint256 nonce = safe.nonce();
        return safe.getTransactionHash(to, 0, data, 0, 0, 0, 0, address(0), address(0), nonce);
    }

    function _submit(ISafe safe, address to, bytes memory data, bytes memory signatures)
        internal
        returns (bool, bytes memory)
    {
        return address(safe)
            .call(
                abi.encodeCall(
                    ISafe.execTransaction, (to, 0, data, 0, 0, 0, 0, address(0), payable(address(0)), signatures)
                )
            );
    }

    /// @dev Safe 가 낸 오류 번호까지 확인. GS013 은 안쪽 호출 거부, GS020 은 서명 부족, GS026 은
    /// 잘못된
    /// 서명
    function _assertSafeRevert(bool ok, bytes memory result, string memory code) internal pure {
        assertFalse(ok);
        assertEq(result, abi.encodeWithSignature("Error(string)", code));
    }

    function _refreshFeed(address feed) internal {
        _refreshFeed(feed, 100);
    }

    /// @dev 복제한 체인에서는 Chainlink 가 갱신되지 않아 가격과 갱신 시각만 바꿈
    function _refreshFeed(address feed, int256 percent) internal {
        (uint80 round, int256 answer,,, uint80 answeredIn) = AggregatorV3Interface(feed).latestRoundData();
        uint256 time = vm.getBlockTimestamp();
        vm.mockCall(
            feed,
            abi.encodeCall(AggregatorV3Interface.latestRoundData, ()),
            abi.encode(round, answer * percent / 100, time, time, answeredIn)
        );
    }
}
