// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

import {DeployGovernance} from "../../../script/DeployGovernance.s.sol";
import {Governance} from "../../../script/GovernanceBase.sol";
import {ChainLog} from "../../../script/LogReader.sol";
import {ISafe} from "../../../script/interfaces/ISafe.sol";
import {GovernanceTest} from "../../GovernanceTest.sol";

/// @notice [SP-001] 권한 구조 배포. 주석의 T 번호는 스펙의 test tree 번호
contract DeployGovernanceTest is GovernanceTest {
    // 읽지 못하게 만들 구간의 시작 블록
    uint256 internal unreadableFrom;

    /* 외부 호출로 감싼 스크립트 함수 */

    function deployGovernance(address[] memory proposers, address[] memory cancellers) external {
        vm.startPrank(DEPLOYER);
        _deployGovernance(proposers, cancellers, DEPLOYER);
        vm.stopPrank();
    }

    function checkGovernance(ChainLog[] memory logs) external view {
        _checkNewGovernance(gov, logs);
    }

    function readAndCheckGovernance(uint256 toBlock) external {
        _checkNewGovernance(gov, _readLogs(address(gov.timelock), gov.deployBlock, toBlock));
    }

    function _fetchLogs(address target, uint256 fromBlock, uint256 toBlock)
        internal
        override
        returns (bool, ChainLog[] memory)
    {
        if (unreadableFrom == 0) return super._fetchLogs(target, fromBlock, toBlock);
        return (fromBlock != unreadableFrom, new ChainLog[](0));
    }

    /* 배포 결과 */

    /// @dev T1.1.1
    function test_Deploy_SetsSafeOwnersAndThreshold() public view {
        assertEq(gov.proposerSafe.getOwners(), _addresses(proposerKeys));
        assertEq(gov.cancellerSafe.getOwners(), _addresses(cancellerKeys));
        assertEq(gov.proposerSafe.getThreshold(), 2);
        assertEq(gov.cancellerSafe.getThreshold(), 2);
    }

    /// @dev T1.1.2
    function test_Deploy_SafesAreOfficialWithoutModulesAndGuard() public view {
        ISafe[2] memory safes = [gov.proposerSafe, gov.cancellerSafe];
        for (uint256 i; i < safes.length; ++i) {
            (address[] memory modules,) = safes[i].getModulesPaginated(address(1), 10);
            assertEq(modules.length, 0);
            assertEq(vm.load(address(safes[i]), keccak256("guard_manager.guard.address")), bytes32(0));
            assertEq(address(uint160(uint256(vm.load(address(safes[i]), 0)))), SAFE_SINGLETON);
        }
    }

    /// @dev T1.2.1
    function test_Deploy_RolesMatchTable() public {
        address[5] memory accounts =
            [address(gov.proposerSafe), address(gov.cancellerSafe), DEPLOYER, OTHER, address(gov.timelock)];
        // 신청, 취소, 권한 변경
        bool[3][5] memory expected = [
            [true, true, false],
            [false, true, false],
            [false, false, false],
            [false, false, false],
            [false, false, true]
        ];
        for (uint256 i; i < accounts.length; ++i) {
            assertEq(gov.timelock.hasRole(gov.timelock.PROPOSER_ROLE(), accounts[i]), expected[i][0]);
            assertEq(gov.timelock.hasRole(gov.timelock.CANCELLER_ROLE(), accounts[i]), expected[i][1]);
            assertEq(gov.timelock.hasRole(gov.timelock.DEFAULT_ADMIN_ROLE(), accounts[i]), expected[i][2]);
        }
        // 실행은 누구나
        assertTrue(gov.timelock.hasRole(gov.timelock.EXECUTOR_ROLE(), address(0)));

        // 권한 구조 검사도 통과
        _checkNewGovernance(gov, _recordedLogs(address(gov.timelock)));
    }

    /// @dev T1.2.2
    function test_Deploy_SetsDelayTo48Hours() public view {
        assertEq(gov.timelock.getMinDelay(), 172_800);
    }

    /// @dev T1.2.3
    function test_Schedule_RevertWhen_Deployer() public {
        _expectMissingRole(DEPLOYER, PROPOSER_ROLE);
        gov.timelock.schedule(address(FACTORY), 0, "", 0, 0, MIN_DELAY);
    }

    /// @dev T1.2.3
    function test_Cancel_RevertWhen_Deployer() public {
        _expectMissingRole(DEPLOYER, CANCELLER_ROLE);
        gov.timelock.cancel(0);
    }

    /// @dev T1.2.3
    function test_GrantRole_RevertWhen_Deployer() public {
        _expectMissingRole(DEPLOYER, ADMIN_ROLE);
        gov.timelock.grantRole(PROPOSER_ROLE, DEPLOYER);
    }

    /// @dev T1.3.1
    function test_Record_MatchesChain() public {
        // when
        Governance memory saved = _fromJson(_toJson(gov));

        // then
        assertEq(abi.encode(saved), abi.encode(gov));
        assertEq(saved.deployBlock, FORK_BLOCK);
        assertEq(saved.deployer, DEPLOYER);
        assertEq(saved.proposerSafe.getOwners(), saved.proposers);
        assertEq(saved.cancellerSafe.getOwners(), saved.cancellers);
        assertTrue(saved.timelock.hasRole(PROPOSER_ROLE, address(saved.proposerSafe)));
    }

    /// @dev QA-14. 실제로 보내지 않은 실행
    function test_Record_KeepsFileWithoutBroadcast() public {
        // given
        string memory path = _governancePath();
        string memory recordBefore = vm.exists(path) ? vm.readFile(path) : "";

        // when
        new DeployGovernance().run(_addresses(_signers("newProposer")), _addresses(_signers("newCanceller")));

        // then
        assertEq(vm.exists(path) ? vm.readFile(path) : "", recordBefore);
    }

    /* 잘못된 입력 */

    /// @dev T2.1.1
    function test_Deploy_RevertWhen_SignerInBothSafes() public {
        address[] memory cancellers = _addresses(cancellerKeys);
        cancellers[2] = gov.proposers[0];
        _assertDeployReverts(gov.proposers, cancellers, abi.encodeWithSelector(DuplicateSigner.selector, cancellers[2]));
    }

    /// @dev T2.1.2
    function test_Deploy_RevertWhen_DeployerIsSigner() public {
        address[] memory cancellers = _addresses(cancellerKeys);
        cancellers[1] = DEPLOYER;
        _assertDeployReverts(gov.proposers, cancellers, abi.encodeWithSelector(DeployerIsSigner.selector));
    }

    /// @dev T2.1.3
    function test_Deploy_RevertWhen_ZeroSigner() public {
        address[] memory cancellers = _addresses(cancellerKeys);
        cancellers[0] = address(0);
        _assertDeployReverts(gov.proposers, cancellers, abi.encodeWithSelector(ZeroSigner.selector));
    }

    function test_Deploy_RevertWhen_SignerCountIsNotThree() public {
        _assertDeployReverts(gov.proposers, new address[](2), abi.encodeWithSelector(InvalidSignerCount.selector));
    }

    /// @dev T2.2.1
    function test_Deploy_RevertWhen_NotSepolia() public {
        // given
        DeployGovernance script = new DeployGovernance();
        vm.chainId(1);

        // when, then
        vm.expectRevert(bytes("Sepolia only"));
        script.run(gov.proposers, gov.cancellers);
    }

    /* 권한 구조 검사 */

    /// @dev T3.1.1
    function test_Check_RevertWhen_DeployerStillAdmin() public {
        _assertHiddenRoleFound(ADMIN_ROLE, DEPLOYER);
    }

    /// @dev T3.2.1
    function test_Attack_HiddenProposer_Blocked() public {
        _assertHiddenRoleFound(PROPOSER_ROLE, OTHER);
    }

    /// @dev T3.2.2
    function test_Attack_HiddenAdmin_Blocked() public {
        _assertHiddenRoleFound(ADMIN_ROLE, OTHER);
    }

    /// @dev T3.2.3. 최종 권한 표는 정상이지만 숨긴 신청이 48시간 뒤 실행됨
    function test_Attack_HiddenChangeByRevokedProposer_Blocked() public {
        // given
        vm.recordLogs();
        vm.startPrank(DEPLOYER);
        gov.timelock = _timelockBeforeRenounce(address(gov.proposerSafe));
        gov.timelock.grantRole(PROPOSER_ROLE, DEPLOYER);
        (bytes memory change,) = _scheduleHiddenGrant();
        gov.timelock.revokeRole(PROPOSER_ROLE, DEPLOYER);
        gov.timelock.renounceRole(ADMIN_ROLE, DEPLOYER);
        vm.stopPrank();
        ChainLog[] memory logs = _recordedLogs(address(gov.timelock));

        // when, then
        vm.expectRevert(abi.encodeWithSelector(UnexpectedRole.selector, PROPOSER_ROLE, DEPLOYER));
        this.checkGovernance(logs);

        // 검사하지 않았다면 다른 지갑이 신청 권한을 얻음
        _assertHiddenGrantWorks(change);
    }

    /// @dev T3.2.4. 권한 기록까지 정상이라 신청 기록으로만 찾을 수 있음
    function test_Attack_HiddenChangeBySwappedSafe_Blocked() public {
        // given
        address[] memory attackers = _addresses(_signers("attacker"));
        gov.proposerSafe = _deploySafe(attackers);
        vm.recordLogs();
        vm.startPrank(DEPLOYER);
        gov.timelock = _timelockBeforeRenounce(address(gov.proposerSafe));
        gov.timelock.renounceRole(ADMIN_ROLE, DEPLOYER);
        vm.stopPrank();
        vm.startPrank(address(gov.proposerSafe));
        (bytes memory change, bytes32 id) = _scheduleHiddenGrant();
        for (uint256 i; i < attackers.length; ++i) {
            // address(1) 은 Safe 서명자 목록의 시작 표시
            address prev = i == 0 ? address(1) : gov.proposers[i - 1];
            gov.proposerSafe.swapOwner(prev, attackers[i], gov.proposers[i]);
        }
        vm.stopPrank();
        ChainLog[] memory logs = _recordedLogs(address(gov.timelock));

        // when, then
        // 권한과 서명자만 보면 통과
        _checkGovernance(gov, logs);
        vm.expectRevert(abi.encodeWithSelector(ChangeAlreadyScheduled.selector, id));
        this.checkGovernance(logs);

        _assertHiddenGrantWorks(change);
    }

    /// @dev T3.3.1
    function test_Check_RevertWhen_LogRangeUnreadable() public {
        // given
        unreadableFrom = FORK_BLOCK + LOG_RANGE;

        // when, then
        vm.expectRevert(
            abi.encodeWithSelector(LogRangeUnreadable.selector, unreadableFrom, unreadableFrom + LOG_RANGE - 1)
        );
        this.readAndCheckGovernance(FORK_BLOCK + 3 * LOG_RANGE);
    }

    /// @dev 읽기는 됐지만 비어 있는 기록
    function test_Check_RevertWhen_LogsEmpty() public {
        vm.expectRevert(abi.encodeWithSelector(MissingRole.selector, ADMIN_ROLE, address(gov.timelock)));
        this.checkGovernance(new ChainLog[](0));
    }

    /* 구조 변경 공격 */

    /// @dev T4.1.1
    function test_Attack_ProposerSetsDelayDirectly_Blocked() public {
        // when, then
        vm.expectRevert(
            abi.encodeWithSelector(TimelockController.TimelockUnauthorizedCaller.selector, address(gov.proposerSafe))
        );
        vm.prank(address(gov.proposerSafe));
        gov.timelock.updateDelay(0);

        // then
        assertEq(gov.timelock.getMinDelay(), 48 hours);
    }

    /// @dev T4.1.2
    function test_Attack_ZeroDelayBefore48Hours_Blocked() public {
        // given
        bytes memory change = abi.encodeCall(TimelockController.updateDelay, (0));
        bytes memory data =
            abi.encodeCall(TimelockController.schedule, (address(gov.timelock), 0, change, 0, 0, MIN_DELAY));
        (bool ok,) = _safeCall(gov.proposerSafe, _two(proposerKeys), address(gov.timelock), data);
        assertTrue(ok);
        vm.warp(vm.getBlockTimestamp() + 48 hours - 1);

        // when, then
        vm.expectPartialRevert(TimelockController.TimelockUnexpectedOperationState.selector);
        gov.timelock.execute(address(gov.timelock), 0, change, 0, 0);

        // then
        assertEq(gov.timelock.getMinDelay(), 48 hours);
    }

    /// @dev T4.2.1
    function test_Attack_SafesGrantRoleDirectly_Blocked() public {
        address[2] memory safes = [address(gov.proposerSafe), address(gov.cancellerSafe)];
        for (uint256 i; i < safes.length; ++i) {
            // when, then
            _expectMissingRole(safes[i], ADMIN_ROLE);
            gov.timelock.grantRole(PROPOSER_ROLE, OTHER);

            // then
            assertFalse(gov.timelock.hasRole(PROPOSER_ROLE, OTHER));
        }
    }

    /* 도우미 */

    function _expectMissingRole(address caller, bytes32 role) internal {
        vm.expectRevert(abi.encodeWithSelector(IAccessControl.AccessControlUnauthorizedAccount.selector, caller, role));
        vm.prank(caller);
    }

    /// @dev 첫 배포 전에 멈춰 배포 지갑의 트랜잭션이 하나도 나가지 않음
    function _assertDeployReverts(address[] memory proposers, address[] memory cancellers, bytes memory err) internal {
        // given
        uint256 nonceBefore = vm.getNonce(DEPLOYER);

        // when, then
        vm.expectRevert(err);
        this.deployGovernance(proposers, cancellers);

        // then
        assertEq(vm.getNonce(DEPLOYER), nonceBefore);
        assertEq(vm.computeCreateAddress(DEPLOYER, nonceBefore).code.length, 0);
    }

    /// @dev 배포 지갑이 아직 관리자인 타임락
    function _timelockBeforeRenounce(address proposerSafe) internal returns (TimelockController timelock) {
        address[] memory proposerRole = new address[](1);
        proposerRole[0] = proposerSafe;
        timelock = new TimelockController(MIN_DELAY, proposerRole, new address[](1), DEPLOYER);
        timelock.grantRole(CANCELLER_ROLE, address(gov.cancellerSafe));
    }

    /// @dev 48시간 뒤 다른 지갑에 신청 권한을 주는 변경
    function _scheduleHiddenGrant() internal returns (bytes memory change, bytes32 id) {
        change = abi.encodeCall(IAccessControl.grantRole, (PROPOSER_ROLE, OTHER));
        gov.timelock.schedule(address(gov.timelock), 0, change, 0, 0, MIN_DELAY);
        id = gov.timelock.hashOperation(address(gov.timelock), 0, change, 0, 0);
    }

    function _assertHiddenGrantWorks(bytes memory change) internal {
        assertFalse(gov.timelock.hasRole(PROPOSER_ROLE, OTHER));
        vm.warp(vm.getBlockTimestamp() + 48 hours);
        gov.timelock.execute(address(gov.timelock), 0, change, 0, 0);
        assertTrue(gov.timelock.hasRole(PROPOSER_ROLE, OTHER));
    }

    /// @dev 배포 지갑이 관리자인 동안 준 권한. 실제 타임락을 배포해 권한을 주고 검사
    function _assertHiddenRoleFound(bytes32 role, address account) internal {
        // given
        vm.recordLogs();
        vm.startPrank(DEPLOYER);
        gov.timelock = _timelockBeforeRenounce(address(gov.proposerSafe));
        if (account != DEPLOYER) {
            gov.timelock.grantRole(role, account);
            gov.timelock.renounceRole(ADMIN_ROLE, DEPLOYER);
        }
        vm.stopPrank();
        ChainLog[] memory logs = _recordedLogs(address(gov.timelock));

        // when, then
        vm.expectRevert(abi.encodeWithSelector(UnexpectedRole.selector, role, account));
        this.checkGovernance(logs);
    }
}
