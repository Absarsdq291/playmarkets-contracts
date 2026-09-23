// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

/**
 * @title BLS
 * @author Playmarkets Team
 * @notice BLS12-381 signature verification built on the EIP-2537 precompiles.
 * @dev Implements the minimal signature size scheme, where a signature is a G1 point and a public key a G2
 * point. That is the shape drand's `bls-unchained-g1-rfc9380` beacons publish.
 *
 * Points are passed in the EIP-2537 encoding: each field element occupies 64 bytes, big endian, left padded
 * with 16 zero bytes. A G1 point is `x || y`, 128 bytes. A G2 point is `x.c0 || x.c1 || y.c0 || y.c1`, 256
 * bytes. The precompiles reject points off the curve or outside the prime order subgroup, so malformed input
 * fails verification instead of passing it.
 *
 * Requires the EIP-2537 precompiles, enabled on Arbitrum One by ArbOS 51.
 */
library BLS {
    /* ========================== CONSTANTS ========================== */

    /// @dev Length of a G1 point in the EIP-2537 encoding.
    uint256 internal constant G1_POINT_LENGTH = 128;

    /// @dev Length of a G2 point in the EIP-2537 encoding.
    uint256 internal constant G2_POINT_LENGTH = 256;

    /// @dev Length of the compressed serialization of a G1 point, i.e. the form beacons publish.
    uint256 internal constant COMPRESSED_G1_POINT_LENGTH = 48;

    /// @dev `MODEXP` precompile, reducing wide uniform bytes into the base field.
    address private constant _MOD_EXP = address(0x05);

    /// @dev `BLS12_G1ADD` precompile.
    address private constant _G1_ADD = address(0x0b);

    /// @dev `BLS12_PAIRING_CHECK` precompile.
    address private constant _PAIRING_CHECK = address(0x0f);

    /// @dev `BLS12_MAP_FP_TO_G1` precompile, implementing RFC 9380's map to curve with the cofactor cleared.
    address private constant _MAP_FP_TO_G1 = address(0x10);

    /// @dev BLS12-381 base field modulus.
    bytes private constant _FIELD_MODULUS =
        hex"1a0111ea397fe69a4b1ba7b6434bacd764774b84f38512bf6730d2a0f6b0f6241eabfffeb153ffffb9feffffffffaaab";

    /// @dev Zero bytes a field element is left padded with in the EIP-2537 encoding.
    bytes private constant _FIELD_PADDING = hex"00000000000000000000000000000000";

    /// @dev Negated G2 generator, making a signature check a single pairing product compared against one.
    bytes private constant _NEGATED_G2_GENERATOR =
        hex"00000000000000000000000000000000024aa2b2f08f0a91260805272dc51051c6e47ad4fa403b02b4510b647ae3d1770bac0326a805bbefd48056c8c121bdb80000000000000000000000000000000013e02b6052719f607dacd3a088274f65596bd0d09920b61ab5da61bbdc7f5049334cf11213945d57e5ac7d055d042b7e000000000000000000000000000000000d1b3cc2c7027888be51d9ef691d77bcb679afda66c73f17f9ee3837a55024f78c71363275a75d75d86bab79f74782aa0000000000000000000000000000000013fa4d4a0ad8b1ce186ed5061789213d993923066dddaf1040bc3ff59f825c78df74f2d75467e25e0f55f8a00fa030ed";

    /// @dev High 16 bytes of `(p - 1) / 2`, against which the sign of a y coordinate is decided.
    uint128 private constant _HALF_FIELD_MODULUS_HIGH = 0x0d0088f51cbff34d258dd3db21a5d66b;

    /// @dev Low 32 bytes of `(p - 1) / 2`.
    uint256 private constant _HALF_FIELD_MODULUS_LOW =
        0xb23ba5c279c2895fb39869507b587b120f55ffff58a9ffffdcff7fffffffd555;

    /// @dev Length of a field element, unpadded.
    uint256 private constant _FIELD_ELEMENT_LENGTH = 48;

    /// @dev Length of the uniform bytes one field element is drawn from, per RFC 9380 for this curve.
    uint256 private constant _UNIFORM_ELEMENT_LENGTH = 64;

    /// @dev Uniform bytes `expand_message_xmd` is asked for, i.e. two field elements worth.
    uint16 private constant _EXPANDED_LENGTH = 128;

    /// @dev Flag marking a serialized point as compressed.
    uint8 private constant _COMPRESSED_FLAG = 0x80;

    /// @dev Flag marking the larger of the two possible y coordinates.
    uint8 private constant _SIGN_FLAG = 0x20;

    /* ========================== ERRORS ========================== */

    /// @dev Thrown when a precompile rejects its input or is not available on this chain.
    error PrecompileCallFailed(address precompile);

    /// @dev Thrown when a point is not in the expected encoding.
    error MalformedPoint();

    /* ========================== FUNCTIONS ========================== */

    /**
     * @dev Verifies `signature` is a BLS signature over `message` under `publicKey`.
     *
     * Checks `e(signature, -g2) * e(hashToG1(message), publicKey) == 1`, which holds exactly when the
     * signature is the secret key applied to the message point.
     *
     * @param signature Signature to verify, a G1 point.
     * @param message Message that was signed.
     * @param domainSeparationTag Domain separation tag of the signature scheme.
     * @param publicKey Public key to verify against, a G2 point.
     * @return valid Whether the signature verifies.
     */
    function verify(
        bytes memory signature,
        bytes memory message,
        bytes memory domainSeparationTag,
        bytes memory publicKey
    ) internal view returns (bool) {
        if (signature.length != G1_POINT_LENGTH || publicKey.length != G2_POINT_LENGTH) {
            return false;
        }

        bytes memory messagePoint = hashToG1(message, domainSeparationTag);

        (bool success, bytes memory output) = _PAIRING_CHECK.staticcall(
            abi.encodePacked(signature, _NEGATED_G2_GENERATOR, messagePoint, publicKey)
        );

        // A point off the curve or outside the subgroup makes the precompile fail outright. That is a failed
        // verification, not a condition worth distinguishing from a wrong signature.
        if (!success || output.length != 32) {
            return false;
        }

        return abi.decode(output, (uint256)) == 1;
    }

    /**
     * @dev Hashes a message to a G1 point, per RFC 9380's `hash_to_curve` for BLS12-381 G1.
     *
     * `expand_message_xmd` with SHA-256 produces two field elements, each mapped to the curve by the
     * precompile, which clears the cofactor. Cofactor clearing is a scalar multiplication and therefore
     * distributes over the sum, so mapping first and adding after matches the specified order.
     *
     * @param message Message to hash.
     * @param domainSeparationTag Domain separation tag of the signature scheme.
     * @return point Message point, a G1 point.
     */
    function hashToG1(bytes memory message, bytes memory domainSeparationTag) internal view returns (bytes memory) {
        bytes memory taggedDomain = abi.encodePacked(domainSeparationTag, uint8(domainSeparationTag.length));

        bytes32 seed = sha256(abi.encodePacked(new bytes(64), message, _EXPANDED_LENGTH, uint8(0), taggedDomain));
        bytes32 first = sha256(abi.encodePacked(seed, uint8(1), taggedDomain));
        bytes32 second = sha256(abi.encodePacked(seed ^ first, uint8(2), taggedDomain));
        bytes32 third = sha256(abi.encodePacked(seed ^ second, uint8(3), taggedDomain));
        bytes32 fourth = sha256(abi.encodePacked(seed ^ third, uint8(4), taggedDomain));

        return _g1Add(_mapToG1(abi.encodePacked(first, second)), _mapToG1(abi.encodePacked(third, fourth)));
    }

    /**
     * @dev Compressed serialization of a G1 point, the 48 byte form beacons publish their signatures in.
     * @param point G1 point to compress.
     * @return compressed Compressed point.
     */
    function compressG1(bytes memory point) internal pure returns (bytes memory) {
        if (point.length != G1_POINT_LENGTH) {
            revert MalformedPoint();
        }

        uint8 flags = _COMPRESSED_FLAG;

        // The sign flag distinguishes y from p - y, and is set for the larger of the two.
        if (_exceedsHalfModulus(_word(point, 64), _word(point, 96))) {
            flags |= _SIGN_FLAG;
        }

        uint128 taggedHigh = uint128(uint256(_word(point, 0))) | (uint128(flags) << 120);

        return abi.encodePacked(bytes16(taggedHigh), _word(point, 32));
    }

    /**
     * @dev Whether a field element exceeds `(p - 1) / 2`.
     * @param highWord Word holding the padding and the high 16 bytes of the element.
     * @param lowWord Word holding the low 32 bytes of the element.
     */
    function _exceedsHalfModulus(bytes32 highWord, bytes32 lowWord) private pure returns (bool) {
        uint128 high = uint128(uint256(highWord));

        if (high != _HALF_FIELD_MODULUS_HIGH) {
            return high > _HALF_FIELD_MODULUS_HIGH;
        }

        return uint256(lowWord) > _HALF_FIELD_MODULUS_LOW;
    }

    /**
     * @dev Maps uniform bytes onto the curve, reducing them into the base field first.
     * @param uniformBytes Uniform bytes to map.
     */
    function _mapToG1(bytes memory uniformBytes) private view returns (bytes memory) {
        bytes memory element = _precompile(
            _MOD_EXP,
            abi.encodePacked(
                _UNIFORM_ELEMENT_LENGTH,
                uint256(1),
                _FIELD_ELEMENT_LENGTH,
                uniformBytes,
                uint8(1),
                _FIELD_MODULUS
            ),
            _FIELD_ELEMENT_LENGTH
        );

        return _precompile(_MAP_FP_TO_G1, abi.encodePacked(_FIELD_PADDING, element), G1_POINT_LENGTH);
    }

    /**
     * @dev Adds two G1 points.
     * @param left First summand.
     * @param right Second summand.
     */
    function _g1Add(bytes memory left, bytes memory right) private view returns (bytes memory) {
        return _precompile(_G1_ADD, abi.encodePacked(left, right), G1_POINT_LENGTH);
    }

    /**
     * @dev Calls a precompile, requiring it to answer with exactly `outputLength` bytes.
     * @param precompile Address of the precompile.
     * @param input Input to pass.
     * @param outputLength Length of the expected output.
     */
    function _precompile(
        address precompile,
        bytes memory input,
        uint256 outputLength
    ) private view returns (bytes memory) {
        (bool success, bytes memory output) = precompile.staticcall(input);

        if (!success || output.length != outputLength) {
            revert PrecompileCallFailed(precompile);
        }

        return output;
    }

    /**
     * @dev Reads the 32 byte word at `offset` of `data`.
     * @param data Bytes to read from.
     * @param offset Offset to read at.
     */
    function _word(bytes memory data, uint256 offset) private pure returns (bytes32 word) {
        assembly {
            word := mload(add(add(data, 0x20), offset))
        }
    }
}
