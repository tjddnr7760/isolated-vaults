// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";

import {AddCollaterals, Asset} from "../../../script/AddCollaterals.s.sol";
import {ISafe} from "../../../script/interfaces/ISafe.sol";
import {TestToken} from "../../../script/testnet/TestToken.sol";
import {KinkedRateModel} from "../../../src/KinkedRateModel.sol";
import {MarketFactory} from "../../../src/MarketFactory.sol";
import {OracleAdapter} from "../../../src/OracleAdapter.sol";
import {IMarket, MarketParams} from "../../../src/interfaces/IMarket.sol";
import {IMarketFactory} from "../../../src/interfaces/IMarketFactory.sol";
import {OwnedByTimelockTest} from "../../OwnedByTimelockTest.sol";

/// @notice 담보 추가 스크립트에서 파일을 쓰지 않는 부분
contract AddCollateralsHarness is AddCollaterals {
    function deployAssets(Asset[] memory assets, address loanToken)
        external
        returns (TestToken[] memory, OracleAdapter[] memory)
    {
        return _deployAssets(assets, loanToken);
    }

    function approvalChanges(MarketFactory factory, OracleAdapter[] memory oracles)
        external
        view
        returns (bytes[] memory)
    {
        return _approvalChanges(factory, oracles);
    }

    function unrecorded(Asset[] memory assets, string memory recorded) external view returns (Asset[] memory) {
        return _unrecorded(assets, recorded);
    }
}

/// @notice [SP-003] 변경 신청과 실행. 주석의 T 번호는 스펙의 test tree 번호
contract ProposeChangeTest is OwnedByTimelockTest {
    /* 정상 변경 */

    /// @dev T1.1.1, T2.1.2
    function test_Execute_EnablesOracleAt48Hours() public {
        // given
        _schedule(_enableOracle(newOracle));
        vm.warp(vm.getBlockTimestamp() + 48 hours);

        // when
        _execute(_enableOracle(newOracle));

        // then
        assertTrue(FACTORY.isOracleEnabled(newOracle));
    }

    /// @dev T1.1.2
    function test_Execute_EnablesIrm() public {
        // given
        address irm = address(new KinkedRateModel(0.8e18, 0, 1e9, 1e10));
        bytes memory change = abi.encodeCall(IMarketFactory.enableIrm, (irm));
        _schedule(change);
        vm.warp(vm.getBlockTimestamp() + 48 hours);

        // when
        _execute(change);

        // then
        assertTrue(FACTORY.isIrmEnabled(irm));
    }

    /// @dev T1.1.3
    function test_Execute_EnablesLltv() public {
        // given
        bytes memory change = abi.encodeCall(IMarketFactory.enableLltv, (0.5e18));
        _schedule(change);
        vm.warp(vm.getBlockTimestamp() + 48 hours);

        // when
        _execute(change);

        // then
        assertTrue(FACTORY.isLltvEnabled(0.5e18));
    }

    /// @dev T1.2.1
    function test_Execute_AllowsAnyone() public {
        // given
        _schedule(_enableOracle(newOracle));
        vm.warp(vm.getBlockTimestamp() + 48 hours);

        // when
        vm.prank(OTHER);
        gov.timelock.execute(address(FACTORY), 0, _enableOracle(newOracle), 0, 0);

        // then
        assertTrue(FACTORY.isOracleEnabled(newOracle));
    }

    /* 대기 시간 */

    /// @dev T2.1.1
    function test_Execute_RevertWhen_Before48Hours() public {
        // given
        _schedule(_enableOracle(newOracle));
        vm.warp(vm.getBlockTimestamp() + 48 hours - 1);

        // when, then
        _expectNotReady();
        _execute(_enableOracle(newOracle));

        // then
        assertFalse(FACTORY.isOracleEnabled(newOracle));
    }

    /// @dev T2.1.3
    function test_Schedule_RevertWhen_DelayTooShort() public {
        // given
        bytes memory change = _enableOracle(newOracle);
        bytes memory data =
            abi.encodeCall(TimelockController.schedule, (address(FACTORY), 0, change, 0, 0, 48 hours - 1));

        // when
        (bool ok, bytes memory result) = _safeCall(gov.proposerSafe, _two(proposerKeys), address(gov.timelock), data);

        // then
        _assertSafeRevert(ok, result, "GS013");
        assertFalse(gov.timelock.isOperation(_operationId(address(FACTORY), change)));
    }

    /// @dev T2.2.1
    function test_Attack_CreateMarketWithPendingOracle_Blocked() public {
        // given
        _schedule(_enableOracle(newOracle));
        MarketParams memory p = VAULT.marketParams();
        p.oracle = newOracle;

        // when, then
        vm.expectRevert(abi.encodeWithSelector(IMarketFactory.OracleNotEnabled.selector, newOracle));
        FACTORY.createMarket(p);
    }

    /* 키 탈취 */

    /// @dev T3.1.1
    function test_Attack_ScheduleWithOneKey_Blocked() public {
        // when
        (bool ok, bytes memory result) = _trySchedule(gov.proposerSafe, _one(proposerKeys[0]));

        // then
        _assertSafeRevert(ok, result, "GS020");
        _assertNotScheduled();
    }

    /// @dev T3.1.2
    function test_Attack_ScheduleWithSameKeyTwice_Blocked() public {
        // given
        uint256[] memory keys = _two(proposerKeys);
        keys[1] = keys[0];

        // when
        (bool ok, bytes memory result) = _trySchedule(gov.proposerSafe, keys);

        // then
        _assertSafeRevert(ok, result, "GS026");
        _assertNotScheduled();
    }

    /// @dev T3.1.3
    function test_Attack_ScheduleWithCancellerKeys_Blocked() public {
        // when
        (bool ok, bytes memory result) = _trySchedule(gov.cancellerSafe, _two(cancellerKeys));

        // then
        _assertSafeRevert(ok, result, "GS013");
        _assertNotScheduled();
    }

    /// @dev T3.2.1
    function test_Attack_ProposerSkipsTimelock_Blocked() public {
        // when
        (bool ok, bytes memory result) =
            _safeCall(gov.proposerSafe, _two(proposerKeys), address(FACTORY), _enableOracle(newOracle));

        // then
        _assertSafeRevert(ok, result, "GS013");
        assertFalse(FACTORY.isOracleEnabled(newOracle));

        // 팩토리가 거부한 이유
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, address(gov.proposerSafe)));
        vm.prank(address(gov.proposerSafe));
        FACTORY.enableOracle(newOracle);
    }

    /// @dev T3.2.2
    function test_Attack_ExecuteDifferentOracle_Blocked() public {
        // given
        address other = _deployOracle();
        _schedule(_enableOracle(newOracle));
        vm.warp(vm.getBlockTimestamp() + 48 hours);

        // when, then
        _expectNotReady();
        _execute(_enableOracle(other));

        // then
        assertFalse(FACTORY.isOracleEnabled(newOracle));
        assertFalse(FACTORY.isOracleEnabled(other));
    }

    /// @dev T3.2.3. 48시간이 지나 실행돼도 타임락에는 기존 vault 의 돈을 옮길 권한이 없음
    function test_Attack_TimelockMovesVaultFunds_Blocked() public {
        // given
        address supplier = makeAddr("supplier");
        address borrower = makeAddr("borrower");
        IERC20 loanToken = IERC20(VAULT.asset());
        IERC20 collateralToken = IERC20(VAULT.COLLATERAL_TOKEN());
        deal(address(loanToken), supplier, 1_000e6);
        deal(address(collateralToken), borrower, 1e18);
        vm.startPrank(supplier);
        loanToken.approve(address(VAULT), 1_000e6);
        uint256 shares = VAULT.deposit(1_000e6, supplier);
        vm.stopPrank();
        vm.startPrank(borrower);
        collateralToken.approve(address(VAULT), 1e18);
        VAULT.supplyCollateral(1e18, borrower);
        vm.stopPrank();

        bytes memory withdraw = abi.encodeCall(VAULT.withdraw, (500e6, OTHER, supplier));
        bytes memory withdrawCollateral = abi.encodeCall(IMarket.withdrawCollateral, (1e18, borrower, OTHER));
        _scheduleTo(address(VAULT), withdraw);
        _scheduleTo(address(VAULT), withdrawCollateral);
        vm.warp(vm.getBlockTimestamp() + 48 hours);

        // when, then
        vm.expectPartialRevert(IERC20Errors.ERC20InsufficientAllowance.selector);
        gov.timelock.execute(address(VAULT), 0, withdraw, 0, 0);
        vm.expectRevert(IMarket.Unauthorized.selector);
        gov.timelock.execute(address(VAULT), 0, withdrawCollateral, 0, 0);

        // then
        assertEq(VAULT.balanceOf(supplier), shares);
        assertEq(VAULT.position(borrower).collateral, 1e18);
        assertEq(loanToken.balanceOf(OTHER), 0);
        assertEq(collateralToken.balanceOf(OTHER), 0);
    }

    /// @dev T3.3.1
    function test_SwapOwner_ReplacesStolenKeyWithTwoSigners() public {
        // when
        address newSigner = _replaceFirstSigner();

        // then
        address[] memory owners = gov.proposerSafe.getOwners();
        assertEq(owners.length, 3);
        assertEq(owners[0], newSigner);
        assertEq(owners[1], vm.addr(proposerKeys[1]));
        assertEq(owners[2], vm.addr(proposerKeys[2]));
        assertEq(gov.proposerSafe.getThreshold(), 2);
    }

    /// @dev T3.3.2
    function test_Attack_ScheduleWithReplacedKey_Blocked() public {
        // given
        _replaceFirstSigner();

        // when
        (bool ok, bytes memory result) = _trySchedule(gov.proposerSafe, _two(proposerKeys));

        // then
        _assertSafeRevert(ok, result, "GS026");
        _assertNotScheduled();
    }

    /* 실패와 반복 */

    /// @dev T4.1.1
    function test_Execute_RevertWhen_AlreadyExecuted() public {
        // given
        _schedule(_enableOracle(newOracle));
        vm.warp(vm.getBlockTimestamp() + 48 hours);
        _execute(_enableOracle(newOracle));

        // when, then
        _expectNotReady();
        _execute(_enableOracle(newOracle));

        // then
        assertTrue(FACTORY.isOracleEnabled(newOracle));
    }

    /// @dev T4.1.2
    function test_Schedule_RevertWhen_AlreadyPending() public {
        // given
        bytes32 id = _schedule(_enableOracle(newOracle));
        uint256 readyAt = gov.timelock.getTimestamp(id);
        vm.warp(vm.getBlockTimestamp() + 1 hours);

        // when
        (bool ok, bytes memory result) = _trySchedule(gov.proposerSafe, _two(proposerKeys));

        // then
        _assertSafeRevert(ok, result, "GS013");
        assertEq(gov.timelock.getTimestamp(id), readyAt);
    }

    /// @dev T4.2.1
    function test_Execute_RevertWhen_OracleAlreadyEnabled() public {
        address enabled = address(VAULT.ORACLE());
        _assertExecuteReverts(_enableOracle(enabled), abi.encodeWithSelector(IMarketFactory.AlreadyEnabled.selector));
        assertTrue(FACTORY.isOracleEnabled(enabled));
    }

    /// @dev T4.2.2
    function test_Execute_RevertWhen_OracleHasNoCode() public {
        _assertExecuteReverts(_enableOracle(OTHER), abi.encodeWithSelector(IMarketFactory.NoCode.selector, OTHER));
        assertFalse(FACTORY.isOracleEnabled(OTHER));
    }

    /// @dev T4.2.3
    function test_Execute_RevertWhen_LltvIs100Percent() public {
        _assertExecuteReverts(
            abi.encodeCall(IMarketFactory.enableLltv, (1e18)),
            abi.encodeWithSelector(IMarketFactory.LltvTooHigh.selector, 1e18)
        );
        assertFalse(FACTORY.isLltvEnabled(1e18));
    }

    /* 담보 추가 스크립트 */

    /// @dev T5.1.1
    function test_AddCollaterals_DeploysWithoutApproval() public {
        // given
        (AddCollateralsHarness script, MarketFactory fresh, Asset[] memory assets) = _collateralSetup();

        // when
        (TestToken[] memory tokens, OracleAdapter[] memory oracles) = script.deployAssets(assets, VAULT.asset());
        bytes[] memory changes = script.approvalChanges(fresh, oracles);

        // then
        assertEq(oracles[0].COLLATERAL_TOKEN(), address(tokens[0]));
        assertFalse(fresh.isOracleEnabled(address(oracles[0])));
        // 오라클 하나와 LLTV 둘
        assertEq(changes.length, 3);
    }

    /// @dev T5.1.2
    function test_AddCollaterals_ChangesEnableOracleAndLltv() public {
        // given
        (AddCollateralsHarness script, MarketFactory fresh, Asset[] memory assets) = _collateralSetup();
        (, OracleAdapter[] memory oracles) = script.deployAssets(assets, VAULT.asset());
        bytes[] memory changes = script.approvalChanges(fresh, oracles);
        for (uint256 i; i < changes.length; ++i) {
            _scheduleTo(address(fresh), changes[i]);
        }
        vm.warp(vm.getBlockTimestamp() + 48 hours);

        // when
        for (uint256 i; i < changes.length; ++i) {
            gov.timelock.execute(address(fresh), 0, changes[i], 0, 0);
        }

        // then
        assertTrue(fresh.isOracleEnabled(address(oracles[0])));
        assertTrue(fresh.isLltvEnabled(0.915e18));
        assertTrue(fresh.isLltvEnabled(0.625e18));
    }

    /// @dev 기록된 담보를 다시 배포하면 기존 오라클 주소가 기록에서 사라짐
    function test_AddCollaterals_SkipsRecorded() public {
        AddCollateralsHarness script = new AddCollateralsHarness();
        Asset[] memory assets = script.sepoliaAssets();
        assertEq(script.unrecorded(assets, vm.readFile("deployments/11155111-collaterals.json")).length, 0);
        assertEq(script.unrecorded(assets, '{"tXAU":{}}').length, assets.length - 1);
    }

    /* 도우미 */

    function _trySchedule(ISafe safe, uint256[] memory keys) internal returns (bool, bytes memory) {
        return _safeCall(safe, keys, address(gov.timelock), _scheduleData(address(FACTORY), _enableOracle(newOracle)));
    }

    function _assertNotScheduled() internal view {
        assertFalse(gov.timelock.isOperation(_operationId(address(FACTORY), _enableOracle(newOracle))));
    }

    function _scheduleTo(address target, bytes memory change) internal {
        (bool ok,) =
            _safeCall(gov.proposerSafe, _two(proposerKeys), address(gov.timelock), _scheduleData(target, change));
        assertTrue(ok);
    }

    function _assertExecuteReverts(bytes memory change, bytes memory err) internal {
        // given
        _schedule(change);
        vm.warp(vm.getBlockTimestamp() + 48 hours);

        // when, then
        vm.expectRevert(err);
        _execute(change);
    }

    /// @dev 뺏긴 첫 번째 키를 나머지 두 명이 교체
    function _replaceFirstSigner() internal returns (address newSigner) {
        newSigner = makeAddr("newSigner");
        uint256[] memory keys = new uint256[](2);
        (keys[0], keys[1]) = (proposerKeys[1], proposerKeys[2]);
        // address(1) 은 Safe 서명자 목록의 시작 표시
        bytes memory data = abi.encodeCall(ISafe.swapOwner, (address(1), vm.addr(proposerKeys[0]), newSigner));
        (bool ok,) = _safeCall(gov.proposerSafe, keys, address(gov.proposerSafe), data);
        assertTrue(ok);
    }

    /// @dev LLTV 승인까지 보려고 타임락이 관리자인 새 팩토리 사용. 배포된 팩토리에는
    /// 이미 승인돼 있음
    function _collateralSetup()
        internal
        returns (AddCollateralsHarness script, MarketFactory fresh, Asset[] memory assets)
    {
        script = new AddCollateralsHarness();
        fresh = new MarketFactory(address(gov.timelock));
        assets = new Asset[](1);
        assets[0] = script.sepoliaAssets()[0];
        // 48시간을 넘긴 뒤라 피드의 갱신 시각만 맞춤
        _refreshFeed(assets[0].feed);
    }
}
