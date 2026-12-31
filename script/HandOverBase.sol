// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {MarketFactory} from "../src/MarketFactory.sol";
import {EventsLib} from "../src/libraries/EventsLib.sol";
import {Governance, GovernanceBase} from "./GovernanceBase.sol";
import {ChainLog} from "./LogReader.sol";

/// @notice 배포 기록에 있는 승인 값
struct Approvals {
    address[] oracles;
    address[] irms;
    uint256[] lltvs;
}

/// @notice 팩토리 관리자를 타임락으로 넘기기와 승인 목록 검사. 스크립트와 포크
/// 테스트가 같이 씀
abstract contract HandOverBase is GovernanceBase {
    /// @notice 배포 기록에 없는 승인. 끌 수 없으므로 이 팩토리는 쓰지 않음
    error UnknownOracle(address oracle);

    error UnknownIrm(address irm);

    error UnknownLltv(uint256 lltv);

    /// @notice 승인돼 있지만 읽은 기록에 없음. 기록을 다 읽지 못했다는 뜻
    error ApprovalLogMissing(bytes32 value);

    error NotHandedOver(address owner, address pendingOwner);

    /// @notice 검사를 통과한 타임락만 다음 관리자로 지정
    /// @param governanceLogs 배포 블록부터 읽은 타임락의 모든 이벤트
    /// @param factoryLogs 배포 블록부터 읽은 팩토리의 모든 이벤트
    function _startHandOver(
        MarketFactory factory,
        Governance memory g,
        Approvals memory recorded,
        ChainLog[] memory governanceLogs,
        ChainLog[] memory factoryLogs
    ) internal {
        _checkNewGovernance(g, governanceLogs);
        _checkApprovals(factory, recorded, factoryLogs);

        factory.transferOwnership(address(g.timelock));
    }

    /// @dev 수락 전 48시간 동안 배포 지갑이 한 일까지 확인
    function _checkHandOver(
        MarketFactory factory,
        Governance memory g,
        Approvals memory recorded,
        ChainLog[] memory governanceLogs,
        ChainLog[] memory factoryLogs
    ) internal view {
        require(
            factory.owner() == address(g.timelock) && factory.pendingOwner() == address(0),
            NotHandedOver(factory.owner(), factory.pendingOwner())
        );
        _checkGovernance(g, governanceLogs);
        _checkApprovals(factory, recorded, factoryLogs);
    }

    function _checkApprovals(MarketFactory factory, Approvals memory recorded, ChainLog[] memory logs) internal view {
        bytes32[] memory oracles = _values(logs, EventsLib.EnableOracle.selector);
        bytes32[] memory irms = _values(logs, EventsLib.EnableIrm.selector);
        bytes32[] memory lltvs = _values(logs, EventsLib.EnableLltv.selector);

        // 체인에 있는 값이 모두 기록에 있는지
        for (uint256 i; i < oracles.length; ++i) {
            require(_contains(_toWords(recorded.oracles), oracles[i]), UnknownOracle(_toAddress(oracles[i])));
        }
        for (uint256 i; i < irms.length; ++i) {
            require(_contains(_toWords(recorded.irms), irms[i]), UnknownIrm(_toAddress(irms[i])));
        }
        for (uint256 i; i < lltvs.length; ++i) {
            require(_contains(_toWords(recorded.lltvs), lltvs[i]), UnknownLltv(uint256(lltvs[i])));
        }

        // 승인된 값의 이벤트를 빠짐없이 읽었는지
        for (uint256 i; i < recorded.oracles.length; ++i) {
            if (factory.isOracleEnabled(recorded.oracles[i])) _requireLogged(oracles, _toWords(recorded.oracles)[i]);
        }
        for (uint256 i; i < recorded.irms.length; ++i) {
            if (factory.isIrmEnabled(recorded.irms[i])) _requireLogged(irms, _toWords(recorded.irms)[i]);
        }
        for (uint256 i; i < recorded.lltvs.length; ++i) {
            if (factory.isLltvEnabled(recorded.lltvs[i])) _requireLogged(lltvs, bytes32(recorded.lltvs[i]));
        }
    }

    /// @dev 승인 이벤트의 값. 주소는 topic, LLTV 는 data 에 있음
    function _values(ChainLog[] memory logs, bytes32 selector) internal pure returns (bytes32[] memory values) {
        values = new bytes32[](logs.length);
        uint256 count;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != selector) continue;
            values[count++] = logs[i].topics.length > 1 ? logs[i].topics[1] : abi.decode(logs[i].data, (bytes32));
        }
        assembly ("memory-safe") {
            mstore(values, count)
        }
    }

    function _requireLogged(bytes32[] memory logged, bytes32 value) internal pure {
        require(_contains(logged, value), ApprovalLogMissing(value));
    }

    function _contains(bytes32[] memory values, bytes32 value) internal pure returns (bool) {
        for (uint256 i; i < values.length; ++i) {
            if (values[i] == value) return true;
        }
        return false;
    }

    function _toWords(address[] memory values) internal pure returns (bytes32[] memory words) {
        words = abi.decode(abi.encode(values), (bytes32[]));
    }

    function _toWords(uint256[] memory values) internal pure returns (bytes32[] memory words) {
        words = abi.decode(abi.encode(values), (bytes32[]));
    }

    function _toAddress(bytes32 word) internal pure returns (address) {
        return address(uint160(uint256(word)));
    }

    /* 배포 기록 */

    /// @param deployment 처음 배포 기록
    /// @param collaterals 나중에 추가한 담보 기록
    function _recordedApprovals(string memory deployment, string memory collaterals)
        internal
        pure
        returns (Approvals memory a)
    {
        string[] memory symbols = vm.parseJsonKeys(collaterals, "$");
        a.oracles = new address[](symbols.length + 2);
        for (uint256 i; i < symbols.length; ++i) {
            a.oracles[i] = vm.parseJsonAddress(collaterals, string.concat(".", symbols[i], ".oracle"));
        }
        a.oracles[symbols.length] = vm.parseJsonAddress(deployment, ".wethOracle");
        a.oracles[symbols.length + 1] = vm.parseJsonAddress(deployment, ".linkOracle");
        a.irms = new address[](1);
        a.irms[0] = vm.parseJsonAddress(deployment, ".irm");
        a.lltvs = vm.parseJsonUintArray(deployment, ".lltvs");
    }
}
