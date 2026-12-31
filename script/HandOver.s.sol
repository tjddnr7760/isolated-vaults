// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";

import {MarketFactory} from "../src/MarketFactory.sol";
import {Governance} from "./GovernanceBase.sol";
import {Approvals, HandOverBase} from "./HandOverBase.sol";
import {ChainLog} from "./LogReader.sol";

/// @notice 팩토리 관리자를 배포 지갑에서 타임락으로 넘기기
/// @dev run 뒤에 신청용 Safe 가 acceptOwnership 을 신청하고, 48시간 뒤 실행한 다음 check 로 확인
contract HandOver is Script, HandOverBase {
    uint256 internal constant SEPOLIA_CHAIN_ID = 11155111;

    /// @notice 시작 검사를 통과하면 타임락을 다음 관리자로 지정. owner 키스토어(--account)로
    /// 서명
    function run() external {
        (
            MarketFactory factory,
            Governance memory g,
            Approvals memory recorded,
            ChainLog[] memory governanceLogs,
            ChainLog[] memory factoryLogs
        ) = _load();

        vm.startBroadcast();
        _startHandOver(factory, g, recorded, governanceLogs, factoryLogs);
        vm.stopBroadcast();
    }

    /// @notice 완료 검사. 수락이 실행된 뒤 사용
    function check() external {
        (
            MarketFactory factory,
            Governance memory g,
            Approvals memory recorded,
            ChainLog[] memory governanceLogs,
            ChainLog[] memory factoryLogs
        ) = _load();

        _checkHandOver(factory, g, recorded, governanceLogs, factoryLogs);
    }

    function _load()
        internal
        returns (
            MarketFactory factory,
            Governance memory g,
            Approvals memory recorded,
            ChainLog[] memory governanceLogs,
            ChainLog[] memory factoryLogs
        )
    {
        require(block.chainid == SEPOLIA_CHAIN_ID, "Sepolia only");
        string memory prefix = string.concat("deployments/", vm.toString(block.chainid));
        string memory deployment = vm.readFile(string.concat(prefix, ".json"));

        factory = MarketFactory(vm.parseJsonAddress(deployment, ".factory"));
        g = _fromJson(vm.readFile(_governancePath()));
        recorded = _recordedApprovals(deployment, vm.readFile(string.concat(prefix, "-collaterals.json")));
        governanceLogs = _readLogs(address(g.timelock), g.deployBlock, block.number);
        factoryLogs = _readLogs(address(factory), vm.parseJsonUint(deployment, ".factoryBlock"), block.number);
    }
}
