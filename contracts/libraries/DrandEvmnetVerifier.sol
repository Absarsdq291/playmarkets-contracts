// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { BLS } from "../dependencies/bls-solidity/BLS.sol";

/**
 * @title DrandEvmnetVerifier
 * @author Playmarkets Team
 * @notice Verifies drand evmnet round signatures.
 * @dev Linked, not inlined, to keep the markets under the code size limit. Uses randa-mu bls-solidity, vendored
 * unmodified at commit 11af179a.
 */
library DrandEvmnetVerifier {
    /* ========================== CONSTANTS ========================== */

    /// @dev evmnet group public key.
    bytes internal constant PUBLIC_KEY =
        hex"07e1d1d335df83fa98462005690372c643340060d205306a9aa8106b6bd0b3820557ec32c2ad488e4d4f6008f89a346f18492092ccc0d594610de2732c8b808f0095685ae3a85ba243747b1b2f426049010f6b73a0cf1d389351d5aaaa1047f6297d3a4f9749b33eb2d904c9d9ebf17224150ddd7abd7567a9bec6c74480ee0b";

    /// @dev Domain separation tag of evmnet's `bls-bn254-unchained-on-g1` scheme.
    bytes private constant _DOMAIN_SEPARATION_TAG = "BLS_SIG_BN254G1_XMD:KECCAK-256_SVDW_RO_NUL_";

    /// @dev Length of a signature.
    uint256 private constant _SIGNATURE_LENGTH = 64;

    /* ========================== FUNCTIONS ========================== */

    /**
     * @dev Whether `signature` is the beacon's signature for `randomnessRound`.
     * @param randomnessRound Beacon round the signature is expected to be for.
     * @param signature Round signature, a 64 byte G1 point.
     * @return valid Whether the signature verifies.
     */
    function verify(uint256 randomnessRound, bytes memory signature) external view returns (bool) {
        if (signature.length != _SIGNATURE_LENGTH) {
            return false;
        }

        BLS.PointG1 memory message = BLS.hashToPoint(
            _DOMAIN_SEPARATION_TAG,
            abi.encodePacked(keccak256(abi.encodePacked(uint64(randomnessRound))))
        );

        (bool pairingSuccess, bool callSuccess) = BLS.verifySingle(
            BLS.g1Unmarshal(signature),
            BLS.g2Unmarshal(PUBLIC_KEY),
            message
        );

        return pairingSuccess && callSuccess;
    }
}
