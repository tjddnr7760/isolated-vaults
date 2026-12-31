// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {ISafe} from "../../../script/interfaces/ISafe.sol";
import {IMarketFactory} from "../../../src/interfaces/IMarketFactory.sol";
import {OwnedByTimelockTest} from "../../OwnedByTimelockTest.sol";

/// @notice [SP-004] 변경 취소. 주석의 T 번호는 스펙의 test tree 번호
contract CancelChangeTest is OwnedByTimelockTest {
    /* 정상 취소 */

    /// @dev T1.1.1
    function test_Cancel_RemovesPendingChange() public {
        // given
        bytes32 id = _schedule(_enableOracle(newOracle));

        // when
        _cancel(id);

        // then
        assertFalse(gov.timelock.isOperation(id));
    }

    /// @dev T1.1.2
    function test_Attack_BadOracleWithTwoProposerKeys_Blocked() public {
        // given
        bytes32 id = _schedule(_enableOracle(newOracle));
        _cancel(id);
        vm.warp(vm.getBlockTimestamp() + 48 hours);

        // when, then
        _expectNotReady();
        _execute(_enableOracle(newOracle));

        // then
        assertFalse(FACTORY.isOracleEnabled(newOracle));
    }

    /// @dev T1.1.3
    function test_Cancel_AllowsProposerSafe() public {
        // given
        bytes32 id = _schedule(_enableOracle(newOracle));

        // when
        (bool ok,) = _tryCancel(gov.proposerSafe, _two(proposerKeys), id);

        // then
        assertTrue(ok);
        assertFalse(gov.timelock.isOperation(id));
    }

    /// @dev T1.1.4
    function test_Attack_RemoveCanceller_Blocked() public {
        // given
        bytes memory change = abi.encodeCall(IAccessControl.revokeRole, (CANCELLER_ROLE, address(gov.cancellerSafe)));
        (bool ok,) = _safeCall(
            gov.proposerSafe, _two(proposerKeys), address(gov.timelock), _scheduleData(address(gov.timelock), change)
        );
        assertTrue(ok);
        bytes32 id = _operationId(address(gov.timelock), change);
        assertTrue(gov.timelock.isOperationPending(id));

        // when
        _cancel(id);

        // then
        assertFalse(gov.timelock.isOperation(id));
        vm.warp(vm.getBlockTimestamp() + 48 hours);
        _expectNotReady();
        gov.timelock.execute(address(gov.timelock), 0, change, 0, 0);
        assertTrue(gov.timelock.hasRole(CANCELLER_ROLE, address(gov.cancellerSafe)));
    }

    /// @dev T1.2.1
    function test_Cancel_WorksAfter48HoursIfNotExecuted() public {
        // given
        bytes32 id = _schedule(_enableOracle(newOracle));
        vm.warp(vm.getBlockTimestamp() + 48 hours);
        assertTrue(gov.timelock.isOperationReady(id));

        // when
        _cancel(id);

        // then
        assertFalse(gov.timelock.isOperation(id));
        _expectNotReady();
        _execute(_enableOracle(newOracle));
    }

    /// @dev T1.2.2
    function test_Cancel_RevertWhen_AlreadyExecuted() public {
        // given
        bytes32 id = _schedule(_enableOracle(newOracle));
        vm.warp(vm.getBlockTimestamp() + 48 hours);
        _execute(_enableOracle(newOracle));

        // when
        (bool ok, bytes memory result) = _tryCancel(gov.cancellerSafe, _two(cancellerKeys), id);

        // then
        _assertSafeRevert(ok, result, "GS013");
        assertTrue(gov.timelock.isOperationDone(id));
        assertTrue(FACTORY.isOracleEnabled(newOracle));
    }

    /// @dev T1.3.1
    function test_Cancel_KeepsOtherChange() public {
        // given
        bytes32 id = _schedule(_enableOracle(newOracle));
        bytes memory other = abi.encodeCall(IMarketFactory.enableLltv, (0.5e18));
        _schedule(other);

        // when
        _cancel(id);

        // then
        vm.warp(vm.getBlockTimestamp() + 48 hours);
        _execute(other);
        assertTrue(FACTORY.isLltvEnabled(0.5e18));
        assertFalse(FACTORY.isOracleEnabled(newOracle));
    }

    /* 권한 없는 취소 */

    /// @dev T2.1.1
    function test_Attack_CancelWithOneKey_Blocked() public {
        // given
        bytes32 id = _schedule(_enableOracle(newOracle));

        // when
        (bool ok, bytes memory result) = _tryCancel(gov.cancellerSafe, _one(cancellerKeys[0]), id);

        // then
        _assertSafeRevert(ok, result, "GS020");
        assertTrue(gov.timelock.isOperationPending(id));
    }

    /// @dev T2.1.2
    function test_Cancel_RevertWhen_NotCanceller() public {
        // given
        bytes32 id = _schedule(_enableOracle(newOracle));
        address[2] memory callers = [DEPLOYER, OTHER];

        for (uint256 i; i < callers.length; ++i) {
            // when, then
            vm.expectRevert(
                abi.encodeWithSelector(
                    IAccessControl.AccessControlUnauthorizedAccount.selector, callers[i], CANCELLER_ROLE
                )
            );
            vm.prank(callers[i]);
            gov.timelock.cancel(id);
        }

        // then
        assertTrue(gov.timelock.isOperationPending(id));
    }

    /// @dev T2.1.3
    function test_Attack_SwapOwnerWithOneKey_Blocked() public {
        // given
        address[] memory ownersBefore = gov.cancellerSafe.getOwners();
        bytes memory data = abi.encodeCall(ISafe.swapOwner, (address(1), ownersBefore[0], OTHER));

        // when
        (bool ok, bytes memory result) =
            _safeCall(gov.cancellerSafe, _one(cancellerKeys[0]), address(gov.cancellerSafe), data);

        // then
        _assertSafeRevert(ok, result, "GS020");
        assertEq(gov.cancellerSafe.getOwners(), ownersBefore);
    }

    /* 취소용 Safe 의 한계 */

    /// @dev T3.1.1
    function test_Canceller_CanOnlyCancel() public {
        address[3] memory targets = [address(gov.timelock), address(gov.timelock), address(FACTORY)];
        bytes[3] memory calls = [
            _scheduleData(address(FACTORY), _enableOracle(newOracle)),
            abi.encodeCall(IAccessControl.grantRole, (PROPOSER_ROLE, address(gov.cancellerSafe))),
            _enableOracle(newOracle)
        ];
        for (uint256 i; i < calls.length; ++i) {
            (bool ok, bytes memory result) = _safeCall(gov.cancellerSafe, _two(cancellerKeys), targets[i], calls[i]);
            _assertSafeRevert(ok, result, "GS013");
        }

        assertFalse(gov.timelock.isOperation(_operationId(address(FACTORY), _enableOracle(newOracle))));
        assertFalse(gov.timelock.hasRole(PROPOSER_ROLE, address(gov.cancellerSafe)));
        assertFalse(FACTORY.isOracleEnabled(newOracle));
    }

    /// @dev T3.1.2
    function test_StolenCancellerKeys_KeepVaultWithdrawAndRepay() public {
        // given
        address user = makeAddr("user");
        IERC20 loanToken = IERC20(VAULT.asset());
        IERC20 collateralToken = IERC20(VAULT.COLLATERAL_TOKEN());
        _refreshFeed(ETH_FEED);
        deal(address(loanToken), user, 10_000e6);
        deal(address(collateralToken), user, 1e18);
        vm.startPrank(user);
        loanToken.approve(address(VAULT), type(uint256).max);
        collateralToken.approve(address(VAULT), type(uint256).max);
        VAULT.deposit(5_000e6, user);
        VAULT.supplyCollateral(1e18, user);
        VAULT.borrow(500e6, user, user);
        vm.stopPrank();
        _cancel(_schedule(_enableOracle(newOracle)));

        // when
        vm.startPrank(user);
        VAULT.withdraw(4_000e6, user, user);
        VAULT.repay(0, VAULT.position(user).borrowShares, user);
        vm.stopPrank();

        // then
        assertEq(VAULT.debtOf(user), 0);
        assertApproxEqAbs(loanToken.balanceOf(user), 9_000e6, 1);
    }

    /* 다시 신청 */

    /// @dev T4.1.1
    function test_Schedule_AfterCancel_WaitsAnother48Hours() public {
        // given
        _cancel(_schedule(_enableOracle(newOracle)));
        vm.warp(vm.getBlockTimestamp() + 47 hours);

        // when
        // 새 대기 시간은 _schedule 이 확인
        _schedule(_enableOracle(newOracle));

        // then
        vm.warp(vm.getBlockTimestamp() + 48 hours - 1);
        _expectNotReady();
        _execute(_enableOracle(newOracle));
        vm.warp(vm.getBlockTimestamp() + 1);
        _execute(_enableOracle(newOracle));
        assertTrue(FACTORY.isOracleEnabled(newOracle));
    }

    /// @dev T4.1.2
    function test_Attack_ReplayOldSignatures_Blocked() public {
        // given
        bytes memory data = _scheduleData(address(FACTORY), _enableOracle(newOracle));
        bytes memory signatures = _sign(gov.proposerSafe, _two(proposerKeys), address(gov.timelock), data);
        (bool ok,) = _submit(gov.proposerSafe, address(gov.timelock), data, signatures);
        assertTrue(ok);
        bytes32 id = _operationId(address(FACTORY), _enableOracle(newOracle));
        _cancel(id);

        // when
        bytes memory result;
        (ok, result) = _submit(gov.proposerSafe, address(gov.timelock), data, signatures);

        // then
        _assertSafeRevert(ok, result, "GS026");
        assertFalse(gov.timelock.isOperation(id));
    }

    /* 도우미 */

    function _tryCancel(ISafe safe, uint256[] memory keys, bytes32 id) internal returns (bool, bytes memory) {
        return _safeCall(safe, keys, address(gov.timelock), abi.encodeCall(TimelockController.cancel, (id)));
    }

    /// @dev 취소용 Safe 가 2명 서명으로 취소
    function _cancel(bytes32 id) internal {
        (bool ok,) = _tryCancel(gov.cancellerSafe, _two(cancellerKeys), id);
        assertTrue(ok);
    }
}
