// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {Script} from "forge-std/Script.sol";

import {KinkedRateModel} from "../src/KinkedRateModel.sol";
import {MarketFactory} from "../src/MarketFactory.sol";
import {OracleAdapter} from "../src/OracleAdapter.sol";
import {MarketParams} from "../src/interfaces/IMarket.sol";
import {AddCollaterals, Asset} from "./AddCollaterals.s.sol";
import {CreateMarkets} from "./CreateMarkets.s.sol";
import {Deploy} from "./Deploy.s.sol";
import {CollateralConfig, DeployBase, DeployConfig} from "./DeployBase.sol";

/// @notice 배포 기록의 컨트랙트가 저장소의 코드와 값으로 만들어졌는지 대조
/// @dev 배포한 노트북이 아닌 기기에서 실행. broadcast 가 없어 체인에 아무것도 보내지
/// 않음
contract CheckDeployment is Script, DeployBase {
    uint256 internal constant SEPOLIA_CHAIN_ID = 11155111;

    /// @notice 저장소의 코드나 값과 다른 컨트랙트
    error DeploymentMismatch(string name, address target);

    struct Recorded {
        MarketFactory factory;
        address loanToken;
        address irm;
    }

    function run() external {
        require(block.chainid == SEPOLIA_CHAIN_ID, "Sepolia only");
        string memory prefix = string.concat("deployments/", vm.toString(block.chainid));
        _checkDeployment(
            vm.readFile(string.concat(prefix, ".json")),
            vm.readFile(string.concat(prefix, "-collaterals.json")),
            vm.readFile(string.concat(prefix, "-markets.json"))
        );
    }

    /// @param deployment 처음 배포 기록
    /// @param collaterals 나중에 추가한 담보 기록
    /// @param markets 추가한 담보의 vault 기록
    function _checkDeployment(string memory deployment, string memory collaterals, string memory markets) internal {
        Recorded memory r = Recorded({
            factory: MarketFactory(vm.parseJsonAddress(deployment, ".factory")),
            loanToken: vm.parseJsonAddress(deployment, ".loanToken"),
            irm: vm.parseJsonAddress(deployment, ".irm")
        });
        // 관리자는 bytecode 에 들어가지 않아 아무 주소나 사용
        _checkCode("factory", address(r.factory), address(new MarketFactory(address(1))));
        _checkCode("irm", r.irm, address(new KinkedRateModel(OPTIMAL_UTILIZATION, BASE_RATE, SLOPE_1, SLOPE_2)));

        DeployConfig memory c = new Deploy().sepoliaConfig();
        _checkFirst(r, c.weth, c.maxStaleness, deployment, "weth");
        _checkFirst(r, c.link, c.maxStaleness, deployment, "link");

        _checkCollaterals(r, collaterals, markets);
    }

    /// @dev 처음 배포한 담보의 오라클과 vault
    function _checkFirst(
        Recorded memory r,
        CollateralConfig memory c,
        uint256 maxStaleness,
        string memory deployment,
        string memory name
    ) internal {
        address oracle = vm.parseJsonAddress(deployment, string.concat(".", name, "Oracle"));
        _checkCode(string.concat(name, "Oracle"), oracle, address(_oracle(c, r.loanToken, maxStaleness)));

        address market = vm.parseJsonAddress(deployment, string.concat(".", name, "Market"));
        _checkMarket(r, string.concat(name, "Market"), market, c.token, oracle, c.lltv);
    }

    /// @dev 나중에 추가한 담보의 오라클과 vault. 피드는 기록이 아니라 스크립트의 값을
    /// 사용
    function _checkCollaterals(Recorded memory r, string memory collaterals, string memory markets) internal {
        AddCollaterals script = new AddCollaterals();
        int256 minAnswer = script.FALLBACK_MIN_ANSWER();
        Asset[] memory assets = script.sepoliaAssets();
        for (uint256 i; i < assets.length; ++i) {
            Asset memory a = assets[i];
            string memory key = string.concat(".", a.symbol);
            address oracle = vm.parseJsonAddress(collaterals, string.concat(key, ".oracle"));
            address token = vm.parseJsonAddress(collaterals, string.concat(key, ".token"));
            OracleAdapter rebuilt =
                new OracleAdapter(a.feed, r.loanToken, token, a.maxStaleness, minAnswer, FALLBACK_MAX_ANSWER);
            _checkCode(string.concat(a.symbol, " oracle"), oracle, address(rebuilt));
        }

        CreateMarkets.Pick[] memory picks = new CreateMarkets().sepoliaPicks();
        for (uint256 i; i < picks.length; ++i) {
            string memory key = string.concat(".", picks[i].symbol);
            _checkMarket(
                r,
                string.concat(picks[i].symbol, " market"),
                vm.parseJsonAddress(markets, key),
                vm.parseJsonAddress(collaterals, string.concat(key, ".token")),
                vm.parseJsonAddress(collaterals, string.concat(key, ".oracle")),
                picks[i].lltv
            );
        }
    }

    /// @dev immutable 값도 bytecode 에 들어 있어 값만 달라도 실패
    function _checkCode(string memory name, address target, address rebuilt) internal view {
        require(target.codehash == rebuilt.codehash, DeploymentMismatch(name, target));
    }

    /// @dev vault 주소는 코드와 값으로 정해짐
    function _checkMarket(
        Recorded memory r,
        string memory name,
        address market,
        address token,
        address oracle,
        uint256 lltv
    ) internal view {
        MarketParams memory p = MarketParams({
            loanToken: r.loanToken,
            collateralToken: token,
            oracle: oracle,
            irm: r.irm,
            lltv: lltv,
            minDebt: MIN_DEBT,
            reserveFactor: RESERVE_FACTOR
        });
        require(
            market == r.factory.computeMarketAddress(p) && r.factory.isMarket(market), DeploymentMismatch(name, market)
        );
    }
}
