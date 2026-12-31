// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";
import {VmSafe} from "forge-std/Vm.sol";

import {Governance, GovernanceBase} from "./GovernanceBase.sol";

/// @notice 신청용 Safe, 취소용 Safe, 48시간 타임락 배포. 팩토리는 건드리지 않음
/// @dev 키는 파일이나 환경 변수에 두지 않고 forge 키스토어(--account)로 서명
contract DeployGovernance is Script, GovernanceBase {
    uint256 internal constant SEPOLIA_CHAIN_ID = 11155111;

    function run(address[] memory proposers, address[] memory cancellers) external returns (Governance memory g) {
        require(block.chainid == SEPOLIA_CHAIN_ID, "Sepolia only");
        address deployer = msg.sender;

        vm.startBroadcast(deployer);
        g = _deployGovernance(proposers, cancellers, deployer);
        vm.stopBroadcast();

        // 미리 실행할 때는 배포되지 않은 주소이므로 기록하지 않음
        if (vm.isContext(VmSafe.ForgeContext.ScriptBroadcast)) vm.writeJson(_toJson(g), _governancePath());
    }

    /// @notice 배포가 끝난 뒤 체인의 권한 기록으로 검사
    function check() external {
        require(block.chainid == SEPOLIA_CHAIN_ID, "Sepolia only");
        Governance memory g = _fromJson(vm.readFile(_governancePath()));
        _checkNewGovernance(g, _readLogs(address(g.timelock), g.deployBlock, block.number));
    }
}
