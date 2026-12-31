// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

import {Governance} from "../../../script/GovernanceBase.sol";
import {Approvals, HandOverBase} from "../../../script/HandOverBase.sol";
import {ChainLog} from "../../../script/LogReader.sol";
import {Market} from "../../../src/Market.sol";
import {OracleAdapter} from "../../../src/OracleAdapter.sol";
import {AggregatorV3Interface} from "../../../src/interfaces/AggregatorV3Interface.sol";
import {MarketParams} from "../../../src/interfaces/IMarket.sol";
import {EventsLib} from "../../../src/libraries/EventsLib.sol";
import {GovernanceTest} from "../../GovernanceTest.sol";

/// @notice [SP-002] 관리자 넘기기. 주석의 T 번호는 스펙의 test tree 번호
contract HandOverTest is GovernanceTest, HandOverBase {
    Market internal constant VAULT = Market(0xb0e5AC95230c900FE71d7820852D7E377dB13d0A);
    AggregatorV3Interface internal constant ETH_FEED =
        AggregatorV3Interface(0x694AA1769357215DE4FAC081bf1f309aDC325306);

    address internal SUPPLIER = makeAddr("supplier");
    address internal BORROWER = makeAddr("borrower");
    address internal LIQUIDATOR = makeAddr("liquidator");

    IERC20 internal loanToken;
    IERC20 internal collateralToken;

    Approvals internal recorded;
    // 배포 때 생긴 타임락 이벤트
    ChainLog[] internal governanceLogs;

    uint256 internal unreadableFrom;

    function setUp() public override {
        super.setUp();
        ChainLog[] memory logs = _recordedLogs(address(gov.timelock));
        for (uint256 i; i < logs.length; ++i) {
            governanceLogs.push(logs[i]);
        }
        recorded = _recordedApprovals(
            vm.readFile("deployments/11155111.json"), vm.readFile("deployments/11155111-collaterals.json")
        );
        loanToken = IERC20(VAULT.asset());
        collateralToken = IERC20(VAULT.COLLATERAL_TOKEN());
    }

    /* 외부 호출로 감싼 스크립트 함수 */

    function startHandOver(ChainLog[] memory factoryLogs) external {
        vm.startPrank(DEPLOYER);
        _startHandOver(FACTORY, gov, recorded, governanceLogs, factoryLogs);
        vm.stopPrank();
    }

    function checkHandOver(ChainLog[] memory factoryLogs) external view {
        _checkHandOver(FACTORY, gov, recorded, governanceLogs, factoryLogs);
    }

    function readAndCheckApprovals(uint256 fromBlock, uint256 toBlock) external {
        _checkApprovals(FACTORY, recorded, _readLogs(address(FACTORY), fromBlock, toBlock));
    }

    function _fetchLogs(address target, uint256 fromBlock, uint256 toBlock)
        internal
        override
        returns (bool, ChainLog[] memory)
    {
        if (unreadableFrom == 0) return super._fetchLogs(target, fromBlock, toBlock);
        return (fromBlock != unreadableFrom, new ChainLog[](0));
    }

    /* 정상 넘기기 */

    /// @dev T1.1.1, T3.1.3
    function test_Start_SetsPendingOwnerOnly() public {
        // when
        this.startHandOver(_approvalLogs());

        // then
        assertEq(FACTORY.owner(), DEPLOYER);
        assertEq(FACTORY.pendingOwner(), address(gov.timelock));
    }

    /// @dev T1.2.1
    function test_Accept_RevertWhen_Before48Hours() public {
        // given
        this.startHandOver(_approvalLogs());
        _scheduleAccept();
        vm.warp(vm.getBlockTimestamp() + 48 hours - 1);

        // when, then
        vm.expectPartialRevert(TimelockController.TimelockUnexpectedOperationState.selector);
        _executeAccept();

        // then
        assertEq(FACTORY.owner(), DEPLOYER);
    }

    /// @dev T1.2.2, T4.1.3
    function test_Accept_SetsTimelockAsOwnerAt48Hours() public {
        // when
        _handOver();

        // then
        assertEq(FACTORY.owner(), address(gov.timelock));
        assertEq(FACTORY.pendingOwner(), address(0));
        this.checkHandOver(_approvalLogs());
    }

    /* 넘긴 뒤 */

    /// @dev T2.1.1
    function test_Attack_DeployerApprovesAfterHandOver_Blocked() public {
        // given
        address badOracle = address(_badOracle());
        _handOver();

        // when, then
        vm.startPrank(DEPLOYER);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, DEPLOYER));
        FACTORY.enableOracle(badOracle);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, DEPLOYER));
        FACTORY.enableIrm(badOracle);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, DEPLOYER));
        FACTORY.enableLltv(0.99e18);
        vm.stopPrank();

        // then
        assertFalse(FACTORY.isOracleEnabled(badOracle));
        assertFalse(FACTORY.isIrmEnabled(badOracle));
        assertFalse(FACTORY.isLltvEnabled(0.99e18));
    }

    /// @dev T2.1.2
    function test_Attack_DeployerTakesOwnershipBack_Blocked() public {
        // given
        _handOver();

        // when, then
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, DEPLOYER));
        vm.prank(DEPLOYER);
        FACTORY.transferOwnership(DEPLOYER);

        // then
        assertEq(FACTORY.owner(), address(gov.timelock));
    }

    /// @dev T2.2.1
    function test_HandOver_KeepsDepositDebtAndCollateral() public {
        // given
        _openPosition();
        bytes memory positionBefore = abi.encode(VAULT.position(BORROWER));
        bytes memory stateBefore = abi.encode(VAULT.marketState());
        uint256 sharesBefore = VAULT.balanceOf(SUPPLIER);

        // when
        _handOver();

        // then
        assertGt(VAULT.position(BORROWER).borrowShares, 0);
        assertGt(sharesBefore, 0);
        assertEq(abi.encode(VAULT.position(BORROWER)), positionBefore);
        assertEq(abi.encode(VAULT.marketState()), stateBefore);
        assertEq(VAULT.balanceOf(SUPPLIER), sharesBefore);
    }

    /// @dev T2.2.2
    function test_HandOver_KeepsVaultWorking() public {
        // given
        _handOver();

        // when, then
        // 예치, 담보 제공, 대출
        _openPosition();
        assertEq(loanToken.balanceOf(BORROWER), VAULT.debtOf(BORROWER));

        // 인출
        vm.prank(SUPPLIER);
        VAULT.withdraw(1_000e6, SUPPLIER, SUPPLIER);
        assertEq(loanToken.balanceOf(SUPPLIER), 1_000e6);

        // 상환
        uint256 debtBefore = VAULT.debtOf(BORROWER);
        vm.startPrank(BORROWER);
        loanToken.approve(address(VAULT), type(uint256).max);
        VAULT.repay(100e6, 0, BORROWER);
        vm.stopPrank();
        assertApproxEqAbs(VAULT.debtOf(BORROWER), debtBefore - 100e6, 1);

        // 가격이 40% 내린 뒤 청산
        _refreshPrice(60);
        deal(address(loanToken), LIQUIDATOR, 100_000e6);
        vm.startPrank(LIQUIDATOR);
        loanToken.approve(address(VAULT), type(uint256).max);
        VAULT.liquidate(BORROWER, 1e18, 0, "");
        vm.stopPrank();
        assertEq(collateralToken.balanceOf(LIQUIDATOR), 1e18);
        assertEq(VAULT.debtOf(BORROWER), 0);
    }

    /// @dev T2.2.3
    function test_HandOver_KeepsMarketCreationWithApprovedValues() public {
        // given
        _handOver();
        MarketParams memory p = VAULT.marketParams();
        p.lltv = 0.77e18;

        // when
        vm.prank(OTHER);
        address created = FACTORY.createMarket(p);

        // then
        assertTrue(FACTORY.isMarket(created));
    }

    /* 잘못된 넘기기 */

    /// @dev T3.1.1
    function test_Start_RevertWhen_GovernanceCheckFails() public {
        // given
        // 배포 지갑이 관리자 권한을 포기하지 않은 타임락
        address[] memory proposerRole = new address[](1);
        proposerRole[0] = address(gov.proposerSafe);
        vm.startPrank(DEPLOYER);
        gov.timelock = new TimelockController(MIN_DELAY, proposerRole, new address[](1), DEPLOYER);
        gov.timelock.grantRole(CANCELLER_ROLE, address(gov.cancellerSafe));
        vm.stopPrank();
        ChainLog[] memory logs = _recordedLogs(address(gov.timelock));
        delete governanceLogs;
        for (uint256 i; i < logs.length; ++i) {
            governanceLogs.push(logs[i]);
        }

        // when, then
        ChainLog[] memory factoryLogs = _approvalLogs();
        vm.expectRevert(abi.encodeWithSelector(UnexpectedRole.selector, ADMIN_ROLE, DEPLOYER));
        this.startHandOver(factoryLogs);

        // then
        assertEq(FACTORY.owner(), DEPLOYER);
        assertEq(FACTORY.pendingOwner(), address(0));
    }

    /// @dev T3.1.2
    function test_Start_RevertWhen_UnknownOracleApproved() public {
        // given
        address badOracle = address(_badOracle());
        vm.prank(DEPLOYER);
        FACTORY.enableOracle(badOracle);
        ChainLog[] memory logs = _concat(_approvalLogs(), _recordedLogs(address(FACTORY)));

        // when, then
        vm.expectRevert(abi.encodeWithSelector(UnknownOracle.selector, badOracle));
        this.startHandOver(logs);

        // then
        assertEq(FACTORY.pendingOwner(), address(0));
    }

    /// @dev 오라클이 아닌 값도 기록에 없으면 거부
    function test_Start_RevertWhen_UnknownIrmApproved() public {
        // given
        address badIrm = address(_badOracle());
        vm.prank(DEPLOYER);
        FACTORY.enableIrm(badIrm);
        ChainLog[] memory logs = _concat(_approvalLogs(), _recordedLogs(address(FACTORY)));

        // when, then
        vm.expectRevert(abi.encodeWithSelector(UnknownIrm.selector, badIrm));
        this.startHandOver(logs);
    }

    /// @dev LLTV 는 주소와 달리 이벤트의 data 에 있음
    function test_Start_RevertWhen_UnknownLltvApproved() public {
        // given
        vm.prank(DEPLOYER);
        FACTORY.enableLltv(0.99e18);
        ChainLog[] memory logs = _concat(_approvalLogs(), _recordedLogs(address(FACTORY)));

        // when, then
        vm.expectRevert(abi.encodeWithSelector(UnknownLltv.selector, 0.99e18));
        this.startHandOver(logs);
    }

    /// @dev T3.1.4
    function test_Start_RevertWhen_LogRangeUnreadable() public {
        // given
        unreadableFrom = 12_117_551 + 2 * LOG_RANGE;

        // when, then
        vm.expectRevert(
            abi.encodeWithSelector(LogRangeUnreadable.selector, unreadableFrom, unreadableFrom + LOG_RANGE - 1)
        );
        this.readAndCheckApprovals(12_117_551, FORK_BLOCK);
    }

    /// @dev 읽기는 됐지만 비어 있는 기록
    function test_Start_RevertWhen_LogsEmpty() public {
        bytes32 first = bytes32(uint256(uint160(recorded.oracles[0])));
        vm.expectRevert(abi.encodeWithSelector(ApprovalLogMissing.selector, first));
        this.startHandOver(new ChainLog[](0));
    }

    /// @dev T3.2.1
    function test_Attack_OtherAcceptsOwnership_Blocked() public {
        // given
        this.startHandOver(_approvalLogs());

        // when, then
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, OTHER));
        vm.prank(OTHER);
        FACTORY.acceptOwnership();

        // then
        assertEq(FACTORY.owner(), DEPLOYER);
        assertEq(FACTORY.pendingOwner(), address(gov.timelock));
    }

    /* 48시간 동안의 배포 지갑 */

    /// @dev T4.1.1
    function test_Attack_DeployerApprovesOracleWhileWaiting_Blocked() public {
        // given
        this.startHandOver(_approvalLogs());
        _scheduleAccept();
        address badOracle = address(_badOracle());
        vm.prank(DEPLOYER);
        FACTORY.enableOracle(badOracle);
        vm.warp(vm.getBlockTimestamp() + 48 hours);
        _executeAccept();
        ChainLog[] memory logs = _concat(_approvalLogs(), _recordedLogs(address(FACTORY)));

        // when, then
        vm.expectRevert(abi.encodeWithSelector(UnknownOracle.selector, badOracle));
        this.checkHandOver(logs);
    }

    /// @dev T4.1.2
    function test_Attack_DeployerChangesPendingOwnerWhileWaiting_Blocked() public {
        // given
        this.startHandOver(_approvalLogs());
        _scheduleAccept();
        vm.prank(DEPLOYER);
        FACTORY.transferOwnership(OTHER);
        vm.warp(vm.getBlockTimestamp() + 48 hours);

        // when, then
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, address(gov.timelock)));
        _executeAccept();

        // then
        ChainLog[] memory logs = _approvalLogs();
        vm.expectRevert(abi.encodeWithSelector(NotHandedOver.selector, DEPLOYER, OTHER));
        this.checkHandOver(logs);
    }

    /* 도우미 */

    /// @dev 배포 기록의 값으로 만든 승인 이벤트. 실제로 승인된 값인지는 검사가
    /// 팩토리에서 확인
    function _approvalLogs() internal view returns (ChainLog[] memory logs) {
        logs = new ChainLog[](recorded.oracles.length + recorded.irms.length + recorded.lltvs.length);
        uint256 n;
        for (uint256 i; i < recorded.oracles.length; ++i) {
            assertTrue(FACTORY.isOracleEnabled(recorded.oracles[i]));
            logs[n++] = _addressLog(EventsLib.EnableOracle.selector, recorded.oracles[i]);
        }
        for (uint256 i; i < recorded.irms.length; ++i) {
            assertTrue(FACTORY.isIrmEnabled(recorded.irms[i]));
            logs[n++] = _addressLog(EventsLib.EnableIrm.selector, recorded.irms[i]);
        }
        for (uint256 i; i < recorded.lltvs.length; ++i) {
            assertTrue(FACTORY.isLltvEnabled(recorded.lltvs[i]));
            bytes32[] memory topics = new bytes32[](1);
            topics[0] = EventsLib.EnableLltv.selector;
            logs[n++] = ChainLog({topics: topics, data: abi.encode(recorded.lltvs[i])});
        }
    }

    function _addressLog(bytes32 selector, address value) internal pure returns (ChainLog memory) {
        bytes32[] memory topics = new bytes32[](2);
        topics[0] = selector;
        topics[1] = bytes32(uint256(uint160(value)));
        return ChainLog({topics: topics, data: ""});
    }

    function _scheduleAccept() internal {
        bytes memory data = abi.encodeCall(
            TimelockController.schedule,
            (address(FACTORY), 0, abi.encodeCall(Ownable2Step.acceptOwnership, ()), 0, 0, MIN_DELAY)
        );
        (bool ok,) = _safeCall(gov.proposerSafe, _two(proposerKeys), address(gov.timelock), data);
        assertTrue(ok);
    }

    function _executeAccept() internal {
        gov.timelock.execute(address(FACTORY), 0, abi.encodeCall(Ownable2Step.acceptOwnership, ()), 0, 0);
    }

    function _handOver() internal {
        this.startHandOver(_approvalLogs());
        _scheduleAccept();
        vm.warp(vm.getBlockTimestamp() + 48 hours);
        _executeAccept();
    }

    /// @dev 기록에 없는 오라클. 가격 상한이 없는 실제 OracleAdapter
    function _badOracle() internal returns (OracleAdapter) {
        return new OracleAdapter(
            address(ETH_FEED), address(loanToken), address(collateralToken), 365 days, 1, type(int192).max
        );
    }

    /// @dev 예치 100,000 USDC, 담보 1 WETH, 담보 가치의 80% 대출
    function _openPosition() internal {
        _refreshPrice(100);
        deal(address(loanToken), SUPPLIER, 100_000e6);
        vm.startPrank(SUPPLIER);
        loanToken.approve(address(VAULT), type(uint256).max);
        VAULT.deposit(100_000e6, SUPPLIER);
        vm.stopPrank();

        (, int256 answer,,,) = ETH_FEED.latestRoundData();
        deal(address(collateralToken), BORROWER, 1e18);
        vm.startPrank(BORROWER);
        collateralToken.approve(address(VAULT), type(uint256).max);
        VAULT.supplyCollateral(1e18, BORROWER);
        // 피드는 8자리, USDC 는 6자리
        // forge-lint: disable-next-line(unsafe-typecast)
        VAULT.borrow(uint256(answer) * 80 / 100 / 100, BORROWER, BORROWER);
        vm.stopPrank();
    }

    /// @dev 복제한 체인에서는 Chainlink 가 갱신되지 않아 가격과 갱신 시각만 바꿈
    function _refreshPrice(int256 percent) internal {
        (uint80 round, int256 answer,,, uint80 answeredIn) = ETH_FEED.latestRoundData();
        uint256 time = vm.getBlockTimestamp();
        vm.mockCall(
            address(ETH_FEED),
            abi.encodeCall(AggregatorV3Interface.latestRoundData, ()),
            abi.encode(round, answer * percent / 100, time, time, answeredIn)
        );
    }
}
