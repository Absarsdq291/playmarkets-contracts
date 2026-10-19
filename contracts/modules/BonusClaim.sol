// SPDX-License-Identifier: MIT

pragma solidity 0.8.30;

import { IERC20 } from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import { ECDSA } from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

import { AccessControlUpgradeable } from "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import { UUPSUpgradeable } from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import { PausableUpgradeable } from "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import { ReentrancyGuardUpgradeable } from "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol";
import { EIP712Upgradeable } from "@openzeppelin/contracts-upgradeable/utils/cryptography/EIP712Upgradeable.sol";

import { IEntryPoint } from "../interfaces/IEntryPoint.sol";
import { _OWNER_ROLE } from "../shared/Constants.sol";
import { IncorrectSignatureRecovery, InvalidAddress, InvalidAmount, InvalidAssignment } from "../shared/Errors.sol";
import { UpdateDefaultAsset, UpdateEntryPoint } from "../shared/Events.sol";
import { _revert } from "../shared/Globals.sol";
import { PositionState } from "../shared/Types.sol";

/**
 * @title BonusClaim
 * @author Playmarkets Team
 * @notice Pays out converted bonus balance from the {Reservoir}, authorized by a backend-signed claim.
 * @dev Holds no funds. Pays through {IEntryPoint-settle}, so it must be configured as a market on the entry point.
 * That makes it able to draw on the reservoir, which is why every claim is capped, each user is capped per calendar
 * month, and claims in a day are capped in total, independently of the signer.
 */
contract BonusClaim is
    EIP712Upgradeable,
    ReentrancyGuardUpgradeable,
    PausableUpgradeable,
    AccessControlUpgradeable,
    UUPSUpgradeable
{
    /* ========================== EVENTS ========================== */

    /**
     * @dev Emitted when a user claims converted bonus balance.
     * @param user Address paid.
     * @param nonce Nonce of the claim, unique per user.
     * @param amount Amount paid.
     */
    event Claim(address indexed user, uint256 indexed nonce, uint256 amount);

    /**
     * @dev Emitted when the address of the signer wallet is changed.
     * @param newSigner Address of the new signer wallet.
     * @param oldSigner Address of the previous signer wallet.
     */
    event UpdateSigner(address newSigner, address oldSigner);

    /**
     * @dev Emitted when the per-claim cap is changed.
     * @param newMaxClaim New maximum amount of a single claim.
     * @param oldMaxClaim Previous maximum amount of a single claim.
     */
    event UpdateMaxClaim(uint256 newMaxClaim, uint256 oldMaxClaim);

    /**
     * @dev Emitted when the per-user monthly cap is changed.
     * @param newMonthlyCap New maximum total a user can claim per calendar month.
     * @param oldMonthlyCap Previous maximum total a user can claim per calendar month.
     */
    event UpdateMonthlyCap(uint256 newMonthlyCap, uint256 oldMonthlyCap);

    /**
     * @dev Emitted when the daily cap is changed.
     * @param newDailyCap New maximum total claimed per day.
     * @param oldDailyCap Previous maximum total claimed per day.
     */
    event UpdateDailyCap(uint256 newDailyCap, uint256 oldDailyCap);

    /* ========================== ERRORS ========================== */

    /// @dev Thrown when a claim is submitted after its deadline.
    error ClaimExpired();

    /// @dev Thrown when a claim's nonce has already been used by the user.
    error NonceAlreadyUsed();

    /// @dev Thrown when a claim exceeds the per-claim cap.
    error ExceededMaxClaim();

    /// @dev Thrown when a claim would take the user's total for the calendar month over the monthly cap.
    error ExceededMonthlyCap();

    /// @dev Thrown when a claim would take the day's total over the daily cap.
    error ExceededDailyCap();

    /* ========================== STATE VARIABLES ========================== */

    // keccak256("Claim(address user,address asset,uint256 amount,uint256 nonce,uint256 deadline)")
    /// @dev Claim typehash.
    bytes32 private constant _CLAIM_TYPEHASH = 0xac093af639c378b4e83876f763f48beedcc5ad2dd7aa87c7b211c50707aec935;

    /* ========================== ERC7201 STORAGE ========================== */

    /// @custom:storage-location erc7201:playmarkets.storage.BonusClaim
    struct BonusClaimStorage {
        address _signer;
        IEntryPoint _entryPoint;
        IERC20 _asset;
        uint256 _maxClaim;
        uint256 _dailyCap;
        mapping(uint256 day => uint256 claimed) _claimedPerDay;
        mapping(address user => mapping(uint256 nonce => bool used)) _usedNonces;
        uint256 _monthlyCap;
        mapping(address user => mapping(uint256 month => uint256 claimed)) _claimedPerMonth;
    }

    // keccak256(abi.encode(uint256(keccak256("playmarkets.storage.BonusClaim")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant BonusClaimStorageLocation =
        0x5031ba6eabe11457be40ea15c1b19d4c4fee1681c1c960da52faae52bd831c00;

    function _getBonusClaimStorage() private pure returns (BonusClaimStorage storage $) {
        assembly {
            $.slot := BonusClaimStorageLocation
        }
    }

    /// @notice Address of the signer wallet.
    function signer() public view returns (address) {
        return _getBonusClaimStorage()._signer;
    }

    /// @notice Address of the entry point contract that pays claims out of the reservoir.
    function entryPoint() public view returns (address) {
        return address(_getBonusClaimStorage()._entryPoint);
    }

    /// @notice Address of the asset claims are paid in.
    function asset() public view returns (address) {
        return address(_getBonusClaimStorage()._asset);
    }

    /// @notice Maximum amount of a single claim.
    function maxClaim() public view returns (uint256) {
        return _getBonusClaimStorage()._maxClaim;
    }

    /// @notice Maximum total a single user can claim per calendar month, in UTC.
    function monthlyCap() public view returns (uint256) {
        return _getBonusClaimStorage()._monthlyCap;
    }

    /**
     * @notice Total `user` has claimed in `month`.
     * @param user Address of the user.
     * @param month Month number, i.e. `year * 12 + month - 1` with January as 1.
     */
    function claimedPerMonth(address user, uint256 month) public view returns (uint256) {
        return _getBonusClaimStorage()._claimedPerMonth[user][month];
    }

    /// @notice Maximum total claimed per day, days counted in UTC from the epoch.
    function dailyCap() public view returns (uint256) {
        return _getBonusClaimStorage()._dailyCap;
    }

    /**
     * @notice Total claimed on `day`.
     * @param day Day number, i.e. `block.timestamp / 1 days`.
     */
    function claimedPerDay(uint256 day) public view returns (uint256) {
        return _getBonusClaimStorage()._claimedPerDay[day];
    }

    /**
     * @notice Whether `user` has used `nonce`.
     * @param user Address of the user.
     * @param nonce Nonce of the claim.
     */
    function isNonceUsed(address user, uint256 nonce) public view returns (bool) {
        return _getBonusClaimStorage()._usedNonces[user][nonce];
    }

    /* ========================== CONSTRUCTOR ========================== */

    /**
     * @dev Disables initializers for the implementation.
     * @custom:oz-upgrades-unsafe-allow constructor
     */
    constructor() {
        _disableInitializers();
    }

    /* ========================== INITIALIZE ========================== */

    /**
     * @notice Initializes parent contracts, roles, and storage.
     * @param initialOwner_ Address that will initially become an owner.
     * @param signer_ Address of the signer wallet. Should be a key used only for claims.
     * @param entryPoint_ Address of the entry point contract.
     * @param asset_ Address of the asset claims are paid in.
     * @param maxClaim_ Maximum amount of a single claim.
     * @param monthlyCap_ Maximum total a single user can claim per calendar month.
     * @param dailyCap_ Maximum total claimed per day.
     */
    function initialize(
        address initialOwner_,
        address signer_,
        IEntryPoint entryPoint_,
        IERC20 asset_,
        uint256 maxClaim_,
        uint256 monthlyCap_,
        uint256 dailyCap_
    ) external initializer {
        __EIP712_init("BonusClaim", "1");
        __ReentrancyGuard_init();
        __Pausable_init();
        __AccessControl_init();
        __UUPSUpgradeable_init();

        if (initialOwner_ == address(0)) {
            _revert(InvalidAddress.selector);
        }

        _setRoleAdmin(_OWNER_ROLE, _OWNER_ROLE);
        _grantRole(_OWNER_ROLE, initialOwner_);

        _updateSigner(signer_);
        _updateEntryPoint(entryPoint_);
        _updateAsset(asset_);
        _updateMaxClaim(maxClaim_);
        _updateMonthlyCap(monthlyCap_);
        _updateDailyCap(dailyCap_);
    }

    /* ========================== FUNCTIONS ========================== */

    /**
     * @notice Pays the caller `amount` of converted bonus balance from the reservoir.
     *
     * Requirements:
     *
     * - the contract must not be paused.
     * - `block.timestamp` must not be past `deadline`.
     * - `nonce` must not have been used by the caller.
     * - `amount` must be non-zero, within the per-claim cap, and within what is left of the caller's monthly cap and
     *   of the day's cap.
     * - `signature` must be the signer's over (caller, asset, amount, nonce, deadline).
     *
     * @param amount Amount to claim.
     * @param nonce Nonce of the claim, unique per user.
     * @param deadline Time after which the claim is invalid.
     * @param signature Signer-provided signature to authorize the claim.
     */
    function claim(
        uint256 amount,
        uint256 nonce,
        uint256 deadline,
        bytes memory signature
    ) external whenNotPaused nonReentrant {
        BonusClaimStorage storage $ = _getBonusClaimStorage();

        if (block.timestamp > deadline) {
            _revert(ClaimExpired.selector);
        }

        if ($._usedNonces[msg.sender][nonce]) {
            _revert(NonceAlreadyUsed.selector);
        }

        if (amount == 0) {
            _revert(InvalidAmount.selector);
        }

        if (amount > $._maxClaim) {
            _revert(ExceededMaxClaim.selector);
        }

        uint256 month = _monthOf(block.timestamp);
        uint256 claimedThisMonth = $._claimedPerMonth[msg.sender][month] + amount;

        if (claimedThisMonth > $._monthlyCap) {
            _revert(ExceededMonthlyCap.selector);
        }

        uint256 day = block.timestamp / 1 days;
        uint256 claimedToday = $._claimedPerDay[day] + amount;

        if (claimedToday > $._dailyCap) {
            _revert(ExceededDailyCap.selector);
        }

        IERC20 cachedAsset = $._asset;
        bytes32 structHash = keccak256(abi.encode(_CLAIM_TYPEHASH, msg.sender, cachedAsset, amount, nonce, deadline));

        if ($._signer != ECDSA.recover(_hashTypedDataV4(structHash), signature)) {
            _revert(IncorrectSignatureRecovery.selector);
        }

        $._usedNonces[msg.sender][nonce] = true;
        $._claimedPerMonth[msg.sender][month] = claimedThisMonth;
        $._claimedPerDay[day] = claimedToday;

        $._entryPoint.settle(cachedAsset, msg.sender, PositionState.PROFIT, amount);

        emit Claim({ user: msg.sender, nonce: nonce, amount: amount });
    }

    /// @notice Pauses claims. Owner-only.
    function pause() external onlyRole(_OWNER_ROLE) {
        _pause();
    }

    /// @notice Unpauses claims. Owner-only.
    function unpause() external onlyRole(_OWNER_ROLE) {
        _unpause();
    }

    /// @notice Updates the address of the signer wallet. Owner-only.
    function updateSigner(address newSigner) external onlyRole(_OWNER_ROLE) {
        _updateSigner(newSigner);
    }

    /// @notice Updates the entry point contract address. Owner-only.
    function updateEntryPoint(IEntryPoint newEntryPoint) external onlyRole(_OWNER_ROLE) {
        _updateEntryPoint(newEntryPoint);
    }

    /// @notice Updates the asset claims are paid in. Owner-only. Claims signed for the old asset stop working.
    function updateAsset(IERC20 newAsset) external onlyRole(_OWNER_ROLE) {
        _updateAsset(newAsset);
    }

    /// @notice Updates the maximum amount of a single claim. Owner-only.
    function updateMaxClaim(uint256 newMaxClaim) external onlyRole(_OWNER_ROLE) {
        _updateMaxClaim(newMaxClaim);
    }

    /// @notice Updates the maximum total a single user can claim per calendar month. Owner-only.
    function updateMonthlyCap(uint256 newMonthlyCap) external onlyRole(_OWNER_ROLE) {
        _updateMonthlyCap(newMonthlyCap);
    }

    /// @notice Updates the maximum total claimed per day. Owner-only.
    function updateDailyCap(uint256 newDailyCap) external onlyRole(_OWNER_ROLE) {
        _updateDailyCap(newDailyCap);
    }

    /**
     * @inheritdoc UUPSUpgradeable
     * @dev Overridden to add validations.
     *
     * Requirements:
     *
     * - the caller must be an owner.
     * - `newImplementation` cannot be the zero address.
     *
     * @param newImplementation Address of the new implementation contract.
     */
    function _authorizeUpgrade(address newImplementation) internal view override onlyRole(_OWNER_ROLE) {
        if (newImplementation == address(0)) {
            _revert(InvalidAddress.selector);
        }
    }

    function _updateSigner(address newSigner) private {
        BonusClaimStorage storage $ = _getBonusClaimStorage();

        if (newSigner == address(0)) {
            _revert(InvalidAddress.selector);
        }

        address oldSigner = $._signer;

        if (newSigner == oldSigner) {
            _revert(InvalidAssignment.selector);
        }

        $._signer = newSigner;

        emit UpdateSigner({ newSigner: newSigner, oldSigner: oldSigner });
    }

    function _updateEntryPoint(IEntryPoint newEntryPoint) private {
        BonusClaimStorage storage $ = _getBonusClaimStorage();

        if (address(newEntryPoint) == address(0)) {
            _revert(InvalidAddress.selector);
        }

        address oldEntryPoint = address($._entryPoint);

        if (address(newEntryPoint) == oldEntryPoint) {
            _revert(InvalidAssignment.selector);
        }

        $._entryPoint = newEntryPoint;

        emit UpdateEntryPoint({ newEntryPoint: address(newEntryPoint), oldEntryPoint: oldEntryPoint });
    }

    function _updateAsset(IERC20 newAsset) private {
        BonusClaimStorage storage $ = _getBonusClaimStorage();

        if (address(newAsset) == address(0)) {
            _revert(InvalidAddress.selector);
        }

        address oldAsset = address($._asset);

        if (address(newAsset) == oldAsset) {
            _revert(InvalidAssignment.selector);
        }

        $._asset = newAsset;

        emit UpdateDefaultAsset({ newDefaultAsset: address(newAsset), oldDefaultAsset: oldAsset });
    }

    function _updateMaxClaim(uint256 newMaxClaim) private {
        BonusClaimStorage storage $ = _getBonusClaimStorage();

        uint256 oldMaxClaim = $._maxClaim;

        if (newMaxClaim == oldMaxClaim) {
            _revert(InvalidAssignment.selector);
        }

        $._maxClaim = newMaxClaim;

        emit UpdateMaxClaim({ newMaxClaim: newMaxClaim, oldMaxClaim: oldMaxClaim });
    }

    function _updateMonthlyCap(uint256 newMonthlyCap) private {
        BonusClaimStorage storage $ = _getBonusClaimStorage();

        uint256 oldMonthlyCap = $._monthlyCap;

        if (newMonthlyCap == oldMonthlyCap) {
            _revert(InvalidAssignment.selector);
        }

        $._monthlyCap = newMonthlyCap;

        emit UpdateMonthlyCap({ newMonthlyCap: newMonthlyCap, oldMonthlyCap: oldMonthlyCap });
    }

    function _updateDailyCap(uint256 newDailyCap) private {
        BonusClaimStorage storage $ = _getBonusClaimStorage();

        uint256 oldDailyCap = $._dailyCap;

        if (newDailyCap == oldDailyCap) {
            _revert(InvalidAssignment.selector);
        }

        $._dailyCap = newDailyCap;

        emit UpdateDailyCap({ newDailyCap: newDailyCap, oldDailyCap: oldDailyCap });
    }

    /**
     * @dev Calendar month, in UTC, of `timestamp`, as `year * 12 + month - 1` with January as 1.
     * Howard Hinnant's `civil_from_days`, restricted to dates from 1970 on.
     * @param timestamp Unix timestamp.
     */
    function _monthOf(uint256 timestamp) internal pure returns (uint256) {
        unchecked {
            uint256 z = timestamp / 1 days + 719_468;
            uint256 era = z / 146_097;
            uint256 dayOfEra = z - era * 146_097;
            uint256 yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365;
            uint256 dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100);
            uint256 shiftedMonth = (5 * dayOfYear + 2) / 153;
            uint256 month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9;
            uint256 year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0);

            return year * 12 + month - 1;
        }
    }
}
