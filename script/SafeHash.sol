// SPDX-License-Identifier: GPL-2.0-or-later
pragma solidity 0.8.28;

/// @notice 지갑 화면과 비교할 값
struct SigningHash {
    bytes32 domainHash;
    bytes32 messageHash;
    bytes32 safeTxHash;
}

/// @notice Safe 1.4.1 에서 서명할 hash 계산. Safe 컨트랙트에 묻지 않음
abstract contract SafeHash {
    bytes32 internal constant DOMAIN_TYPEHASH = keccak256("EIP712Domain(uint256 chainId,address verifyingContract)");
    bytes32 internal constant SAFE_TX_TYPEHASH = keccak256(
        "SafeTx(address to,uint256 value,bytes data,uint8 operation,uint256 safeTxGas,uint256 baseGas,uint256 gasPrice,address gasToken,address refundReceiver,uint256 nonce)"
    );

    /// @dev 일반 호출, ETH 0, 수수료 환급 없음으로 고정. 하나라도 다르면 hash 가 달라짐
    function _signingHash(address safe, address to, bytes memory data, uint256 nonce)
        internal
        view
        returns (SigningHash memory h)
    {
        h.domainHash = keccak256(abi.encode(DOMAIN_TYPEHASH, block.chainid, safe));
        // operation, safeTxGas, baseGas, gasPrice, gasToken, refundReceiver
        bytes memory fixedFields = abi.encode(uint256(0), uint256(0), uint256(0), uint256(0), address(0), address(0));
        h.messageHash = keccak256(
            bytes.concat(abi.encode(SAFE_TX_TYPEHASH, to, uint256(0), keccak256(data)), fixedFields, abi.encode(nonce))
        );
        h.safeTxHash = keccak256(abi.encodePacked(hex"1901", h.domainHash, h.messageHash));
    }
}
