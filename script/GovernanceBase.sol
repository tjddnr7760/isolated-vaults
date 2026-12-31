// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {TimelockController} from "@openzeppelin/contracts/governance/TimelockController.sol";

import {ChainLog, LogReader} from "./LogReader.sol";
import {ISafe, ISafeProxyFactory} from "./interfaces/ISafe.sol";

struct Governance {
    TimelockController timelock;
    // 변경을 신청하는 Safe
    ISafe proposerSafe;
    // 대기 중인 변경을 취소하는 Safe
    ISafe cancellerSafe;
    address[] proposers;
    address[] cancellers;
    // 배포 중에만 타임락 관리자였던 지갑
    address deployer;
    // 권한 기록을 읽기 시작할 블록
    uint256 deployBlock;
}

/// @notice 권한 구조의 배포와 검사. 스크립트와 포크 테스트가 같이 씀
/// @dev 배포의 모든 호출은 deployer 가 보낸다고 가정. 스크립트는 broadcast, 테스트는 prank 로
/// 맞춤
abstract contract GovernanceBase is LogReader {
    uint256 internal constant MIN_DELAY = 48 hours;
    uint256 internal constant SAFE_OWNERS = 3;
    uint256 internal constant SAFE_THRESHOLD = 2;

    // Sepolia 의 공식 Safe 1.4.1
    address internal constant SAFE_SINGLETON = 0x29fcB43b46531BcA003ddC8FCB67FFE91900C762;
    address internal constant SAFE_PROXY_FACTORY = 0x4e1DCf7AD4e460CfD30791CCC4F9c8a4f820ec67;
    address internal constant SAFE_FALLBACK_HANDLER = 0xfd0732Dc9E303f09fCEf3a7388Ad10A83459Ec99;

    // Safe 가 구현 주소와 가드를 두는 저장소 위치
    bytes32 internal constant SAFE_SINGLETON_SLOT = 0;
    bytes32 internal constant SAFE_GUARD_SLOT = keccak256("guard_manager.guard.address");
    address internal constant SAFE_MODULES_START = address(1);

    bytes32 internal constant ADMIN_ROLE = 0x00;
    bytes32 internal constant PROPOSER_ROLE = keccak256("PROPOSER_ROLE");
    bytes32 internal constant CANCELLER_ROLE = keccak256("CANCELLER_ROLE");
    bytes32 internal constant EXECUTOR_ROLE = keccak256("EXECUTOR_ROLE");
    // 실행 권한을 이 주소에 주면 누구나 실행 가능
    address internal constant ANYONE = address(0);

    error InvalidSignerCount();

    error ZeroSigner();

    error DeployerIsSigner();

    error DuplicateSigner(address signer);

    error WrongDelay(uint256 delay);

    /// @notice 서명자, 필요한 서명 수, 구현 주소, 모듈, 가드 중 하나가 다른 Safe
    error WrongSafe(address safe);

    /// @notice 권한 표에 없는 지갑이 가졌거나 가진 적이 있는 권한
    error UnexpectedRole(bytes32 role, address account);

    /// @notice 권한 표에 있지만 체인이나 권한 기록에 없는 권한
    error MissingRole(bytes32 role, address account);

    /// @notice 관리자를 넘기기 전에 이미 신청된 변경
    error ChangeAlreadyScheduled(bytes32 id);

    /* 배포 */

    function _deployGovernance(address[] memory proposers, address[] memory cancellers, address deployer)
        internal
        returns (Governance memory g)
    {
        // broadcast 는 여러 트랜잭션이므로 첫 배포 전에 입력을 모두 확인
        _checkSigners(proposers, cancellers, deployer);

        g.proposers = proposers;
        g.cancellers = cancellers;
        g.deployer = deployer;
        g.deployBlock = block.number;
        g.proposerSafe = _deploySafe(proposers);
        g.cancellerSafe = _deploySafe(cancellers);

        address[] memory proposerRole = new address[](1);
        proposerRole[0] = address(g.proposerSafe);
        address[] memory executorRole = new address[](1);
        executorRole[0] = ANYONE;
        g.timelock = new TimelockController(MIN_DELAY, proposerRole, executorRole, deployer);

        g.timelock.grantRole(CANCELLER_ROLE, address(g.cancellerSafe));
        g.timelock.renounceRole(ADMIN_ROLE, deployer);
    }

    function _deploySafe(address[] memory owners) internal returns (ISafe) {
        bytes memory initializer = abi.encodeCall(
            ISafe.setup,
            (owners, SAFE_THRESHOLD, address(0), "", SAFE_FALLBACK_HANDLER, address(0), 0, payable(address(0)))
        );
        // 같은 서명자로 다시 배포해도 주소가 겹치지 않도록 블록 번호 사용
        return
            ISafe(ISafeProxyFactory(SAFE_PROXY_FACTORY).createProxyWithNonce(SAFE_SINGLETON, initializer, block.number));
    }

    function _checkSigners(address[] memory proposers, address[] memory cancellers, address deployer) internal pure {
        require(proposers.length == SAFE_OWNERS && cancellers.length == SAFE_OWNERS, InvalidSignerCount());

        address[] memory all = new address[](2 * SAFE_OWNERS);
        for (uint256 i; i < SAFE_OWNERS; ++i) {
            all[i] = proposers[i];
            all[SAFE_OWNERS + i] = cancellers[i];
        }
        for (uint256 i; i < all.length; ++i) {
            require(all[i] != address(0), ZeroSigner());
            require(all[i] != deployer, DeployerIsSigner());
            for (uint256 j; j < i; ++j) {
                require(all[i] != all[j], DuplicateSigner(all[i]));
            }
        }
    }

    /* 검사 */

    /// @notice 관리자를 넘기기 전 검사. 배포 중에 숨겨 둔 신청까지 확인
    /// @param logs 배포 블록부터 읽은 타임락의 모든 이벤트
    function _checkNewGovernance(Governance memory g, ChainLog[] memory logs) internal view {
        _checkGovernance(g, logs);
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == TimelockController.CallScheduled.selector) {
                revert ChangeAlreadyScheduled(logs[i].topics[1]);
            }
        }
    }

    /// @param logs 배포 블록부터 읽은 타임락의 모든 이벤트
    function _checkGovernance(Governance memory g, ChainLog[] memory logs) internal view {
        require(g.timelock.getMinDelay() == MIN_DELAY, WrongDelay(g.timelock.getMinDelay()));
        _checkSafe(g.proposerSafe, g.proposers);
        _checkSafe(g.cancellerSafe, g.cancellers);

        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != IAccessControl.RoleGranted.selector) continue;
            bytes32 role = logs[i].topics[1];
            address account = address(uint160(uint256(logs[i].topics[2])));
            // 지금은 없는 권한도 거부. 배포 지갑이 잠시 가졌던 관리자 권한만 예외
            bool renouncedDeployer = role == ADMIN_ROLE && account == g.deployer && !g.timelock.hasRole(role, account);
            require(renouncedDeployer || _isExpectedRole(g, role, account), UnexpectedRole(role, account));
        }

        _checkRole(g, logs, ADMIN_ROLE, address(g.timelock));
        _checkRole(g, logs, PROPOSER_ROLE, address(g.proposerSafe));
        _checkRole(g, logs, CANCELLER_ROLE, address(g.proposerSafe));
        _checkRole(g, logs, CANCELLER_ROLE, address(g.cancellerSafe));
        _checkRole(g, logs, EXECUTOR_ROLE, ANYONE);
    }

    function _isExpectedRole(Governance memory g, bytes32 role, address account) internal pure returns (bool) {
        if (role == ADMIN_ROLE) return account == address(g.timelock);
        if (role == PROPOSER_ROLE) return account == address(g.proposerSafe);
        if (role == CANCELLER_ROLE) return account == address(g.proposerSafe) || account == address(g.cancellerSafe);
        return role == EXECUTOR_ROLE && account == ANYONE;
    }

    /// @dev 기록에도 있어야 통과. 빈 기록이나 늦은 시작 블록으로 검사를 지나치지 못하게
    /// 함
    function _checkRole(Governance memory g, ChainLog[] memory logs, bytes32 role, address account) internal view {
        bool found;
        for (uint256 i; i < logs.length && !found; ++i) {
            found = logs[i].topics[0] == IAccessControl.RoleGranted.selector && logs[i].topics[1] == role
                && logs[i].topics[2] == bytes32(uint256(uint160(account)));
        }
        require(found && g.timelock.hasRole(role, account), MissingRole(role, account));
    }

    function _checkSafe(ISafe safe, address[] memory owners) internal view {
        (address[] memory modules,) = safe.getModulesPaginated(SAFE_MODULES_START, 1);
        require(
            keccak256(abi.encode(safe.getOwners())) == keccak256(abi.encode(owners))
                && safe.getThreshold() == SAFE_THRESHOLD && modules.length == 0
                && vm.load(address(safe), SAFE_GUARD_SLOT) == 0
                && vm.load(address(safe), SAFE_SINGLETON_SLOT) == bytes32(uint256(uint160(SAFE_SINGLETON))),
            WrongSafe(address(safe))
        );
    }

    /* 배포 기록 */

    function _governancePath() internal view returns (string memory) {
        return string.concat("deployments/", vm.toString(block.chainid), "-governance.json");
    }

    function _toJson(Governance memory g) internal returns (string memory) {
        string memory key = "governance";
        vm.serializeAddress(key, "timelock", address(g.timelock));
        vm.serializeAddress(key, "proposerSafe", address(g.proposerSafe));
        vm.serializeAddress(key, "cancellerSafe", address(g.cancellerSafe));
        vm.serializeAddress(key, "proposers", g.proposers);
        vm.serializeAddress(key, "cancellers", g.cancellers);
        vm.serializeAddress(key, "deployer", g.deployer);
        return vm.serializeUint(key, "deployBlock", g.deployBlock);
    }

    function _fromJson(string memory json) internal pure returns (Governance memory) {
        return Governance({
            timelock: TimelockController(payable(vm.parseJsonAddress(json, ".timelock"))),
            proposerSafe: ISafe(vm.parseJsonAddress(json, ".proposerSafe")),
            cancellerSafe: ISafe(vm.parseJsonAddress(json, ".cancellerSafe")),
            proposers: vm.parseJsonAddressArray(json, ".proposers"),
            cancellers: vm.parseJsonAddressArray(json, ".cancellers"),
            deployer: vm.parseJsonAddress(json, ".deployer"),
            deployBlock: vm.parseJsonUint(json, ".deployBlock")
        });
    }
}
