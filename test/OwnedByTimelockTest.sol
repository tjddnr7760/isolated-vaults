// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

import {ChangeBase} from "../script/ChangeBase.sol";
import {OracleAdapter} from "../src/OracleAdapter.sol";
import {IMarketFactory} from "../src/interfaces/IMarketFactory.sol";
import {Market} from "../src/Market.sol";
import {GovernanceTest} from "./GovernanceTest.sol";

/// @notice 관리자가 타임락으로 넘어간 뒤의 테스트 바탕
abstract contract OwnedByTimelockTest is GovernanceTest, ChangeBase {
    Market internal constant VAULT = Market(0xb0e5AC95230c900FE71d7820852D7E377dB13d0A);
    address internal constant ETH_FEED = 0x694AA1769357215DE4FAC081bf1f309aDC325306;

    // 새로 승인할 오라클
    address internal newOracle;

    function setUp() public virtual override {
        super.setUp();
        newOracle = _deployOracle();

        bytes memory accept = abi.encodeCall(Ownable2Step.acceptOwnership, ());
        vm.prank(DEPLOYER);
        FACTORY.transferOwnership(address(gov.timelock));
        _schedule(accept);
        vm.warp(vm.getBlockTimestamp() + 48 hours);
        _execute(accept);
        assertEq(FACTORY.owner(), address(gov.timelock));
    }

    function _deployOracle() internal returns (address) {
        return address(new OracleAdapter(ETH_FEED, VAULT.asset(), VAULT.COLLATERAL_TOKEN(), 4500, 1e6, 1_000_000e8));
    }

    function _enableOracle(address oracle) internal pure returns (bytes memory) {
        return abi.encodeCall(IMarketFactory.enableOracle, (oracle));
    }

    /// @dev 신청용 Safe 가 2명 서명으로 신청
    function _schedule(bytes memory change) internal returns (bytes32 id) {
        (bool ok,) = _safeCall(
            gov.proposerSafe, _two(proposerKeys), address(gov.timelock), _scheduleData(address(FACTORY), change)
        );
        assertTrue(ok);
        id = _operationId(address(FACTORY), change);
        assertEq(gov.timelock.getTimestamp(id), vm.getBlockTimestamp() + 48 hours);
    }

    function _execute(bytes memory change) internal {
        gov.timelock.execute(address(FACTORY), 0, change, 0, 0);
    }

    function _expectNotReady() internal {
        vm.expectPartialRevert(TimelockController.TimelockUnexpectedOperationState.selector);
    }

    function _one(uint256 key) internal pure returns (uint256[] memory keys) {
        keys = new uint256[](1);
        keys[0] = key;
    }
}
