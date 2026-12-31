// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {CheckDeployment} from "../../../script/CheckDeployment.s.sol";
import {OracleAdapter} from "../../../src/OracleAdapter.sol";
import {MarketParams} from "../../../src/interfaces/IMarket.sol";
import {GovernanceTest} from "../../GovernanceTest.sol";

contract CheckDeploymentHarness is CheckDeployment {
    function check(string memory deployment, string memory collaterals, string memory markets) external {
        _checkDeployment(deployment, collaterals, markets);
    }
}

/// @notice 실제 Sepolia 배포와 조작한 배포의 대조
contract CheckDeploymentTest is GovernanceTest {
    address internal constant WETH = 0xfFf9976782d46CC05630D1f6eBAb18b2324d6B14;
    address internal constant LINK_FEED = 0xc59E3633BAAC79493d908e63626716e204A45EdF;

    CheckDeploymentHarness internal script;
    string internal deployment;
    string internal collaterals;
    string internal markets;

    function setUp() public override {
        vm.createSelectFork(ARCHIVE_RPC, FORK_BLOCK);
        script = new CheckDeploymentHarness();
        deployment = vm.readFile("deployments/11155111.json");
        collaterals = vm.readFile("deployments/11155111-collaterals.json");
        markets = vm.readFile("deployments/11155111-markets.json");
    }

    // T1.1.1
    function test_CheckDeployment() public {
        script.check(deployment, collaterals, markets);
    }

    // T1.2.1
    function test_Attack_DifferentFactoryCode_Blocked() public {
        // given 팩토리의 코드가 한 바이트 다름
        bytes memory code = address(FACTORY).code;
        code[code.length - 1] ^= 0x01;
        vm.etch(address(FACTORY), code);

        // when, then
        _expectMismatch("factory", address(FACTORY));
        script.check(deployment, collaterals, markets);
    }

    // T1.2.2
    function test_Attack_DifferentFeed_Blocked() public {
        // given 코드는 같고 가격 피드만 LINK 인 WETH 오라클
        OracleAdapter real = OracleAdapter(vm.parseJsonAddress(deployment, ".wethOracle"));
        OracleAdapter fake = new OracleAdapter(
            LINK_FEED, real.LOAN_TOKEN(), WETH, real.MAX_STALENESS(), real.MIN_ANSWER(), real.MAX_ANSWER()
        );
        _record(address(real), address(fake));

        // when, then
        _expectMismatch("wethOracle", address(fake));
        script.check(deployment, collaterals, markets);
    }

    // T1.2.3
    function test_Attack_DifferentLltv_Blocked() public {
        // given 진짜 팩토리로 만들었지만 LLTV 가 91.5% 인 WETH vault
        address fake = FACTORY.createMarket(
            MarketParams({
                loanToken: vm.parseJsonAddress(deployment, ".loanToken"),
                collateralToken: WETH,
                oracle: vm.parseJsonAddress(deployment, ".wethOracle"),
                irm: vm.parseJsonAddress(deployment, ".irm"),
                lltv: 0.915e18,
                minDebt: 200e6,
                reserveFactor: 0.1e18
            })
        );
        assertTrue(FACTORY.isMarket(fake));
        _record(vm.parseJsonAddress(deployment, ".wethMarket"), fake);

        // when, then
        _expectMismatch("wethMarket", fake);
        script.check(deployment, collaterals, markets);
    }

    /* 도우미 */

    /// @dev 배포 기록의 주소를 바꿔 적음
    function _record(address real, address fake) internal {
        deployment = vm.replace(deployment, vm.toString(real), vm.toString(fake));
    }

    function _expectMismatch(string memory name, address target) internal {
        vm.expectRevert(abi.encodeWithSelector(CheckDeployment.DeploymentMismatch.selector, name, target));
    }
}
