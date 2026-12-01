// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title ScanBonus — Talvio Scan claim bonus
/// @notice Pays an automatic $SCAN bonus for every Scan whose main claim has
///         already been executed on the Talvio Scan claim contract.
///         Free scans earn 40% of their claim amount on top.
///         Paid scans earn a flat 100,000 $SCAN on top.
///         Each token id can earn the bonus once, paid to its current owner.
///         The bonus transaction is appended to the wallet's claim file, so
///         agents submit it in the same sweep as the claim itself.

interface IERC20 {
    function transfer(address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

interface IScanNFT {
    function ownerOf(uint256 tokenId) external view returns (address);
}

interface IScanClaim {
    function claimed(uint256 tokenId) external view returns (uint256);
    function preview(uint256 tokenId)
        external
        view
        returns (uint256 amount, uint256 fee, bool claimable, uint256 opensAt);
}

contract ScanBonus {
    IERC20 public immutable token;
    IScanNFT public immutable nft;
    IScanClaim public immutable claimContract;

    address public owner;
    bool public active = true;

    uint256 public constant FREE_BONUS_PERCENT = 40; // 40% of the claim amount
    uint256 public constant PAID_BONUS = 100_000 ether; // flat, per paid scan

    mapping(uint256 => bool) public bonused;
    mapping(uint256 => bool) public isPaid;

    uint256 public totalBonusesPaid;
    uint256 public bonusCount;

    event BonusPaid(address indexed wallet, uint256 total, uint256 count);
    event BonusFor(address indexed wallet, uint256 indexed tokenId, uint256 amount, bool paid);
    event PaidSet(uint256 count);
    event ActiveSet(bool active);
    event Withdrawn(address indexed to, uint256 amount);

    modifier onlyOwner() {
        require(msg.sender == owner, "not owner");
        _;
    }

    constructor(address _token, address _nft, address _claimContract) {
        token = IERC20(_token);
        nft = IScanNFT(_nft);
        claimContract = IScanClaim(_claimContract);
        owner = msg.sender;
    }

    /// @notice The bonus a token id would earn right now (0 once bonused).
    function bonusOf(uint256 tokenId) public view returns (uint256) {
        if (bonused[tokenId]) return 0;
        if (isPaid[tokenId]) return PAID_BONUS;
        (uint256 amount, , , ) = claimContract.preview(tokenId);
        return (amount * FREE_BONUS_PERCENT) / 100;
    }

    /// @notice Claim the bonus for token ids whose main claim already landed.
    ///         One call handles the whole batch; pays the caller in one transfer.
    function claimBonus(uint256[] calldata tokenIds) external {
        require(active, "bonus not active");
        require(tokenIds.length > 0, "empty batch");
        uint256 total = 0;
        for (uint256 i = 0; i < tokenIds.length; i++) {
            uint256 id = tokenIds[i];
            require(!bonused[id], "bonus already paid");
            require(claimContract.claimed(id) != 0, "main claim not done");
            require(nft.ownerOf(id) == msg.sender, "not token owner");
            uint256 bonus = bonusOf(id);
            bonused[id] = true;
            total += bonus;
            emit BonusFor(msg.sender, id, bonus, isPaid[id]);
        }
        require(total > 0, "nothing to pay");
        require(token.balanceOf(address(this)) >= total, "bonus pool empty");
        totalBonusesPaid += total;
        bonusCount += tokenIds.length;
        require(token.transfer(msg.sender, total), "transfer failed");
        emit BonusPaid(msg.sender, total, tokenIds.length);
    }

    /// @notice Owner marks token ids that were paid scans (from the Scanned event).
    function setPaid(uint256[] calldata tokenIds, bool paid) external onlyOwner {
        for (uint256 i = 0; i < tokenIds.length; i++) {
            isPaid[tokenIds[i]] = paid;
        }
        emit PaidSet(tokenIds.length);
    }

    function setActive(bool _active) external onlyOwner {
        active = _active;
        emit ActiveSet(_active);
    }

    /// @notice Owner can recover unspent $SCAN (e.g. after the bonus ends).
    function withdraw(uint256 amount) external onlyOwner {
        require(token.transfer(owner, amount), "transfer failed");
        emit Withdrawn(owner, amount);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "zero address");
        owner = newOwner;
    }

    function poolBalance() external view returns (uint256) {
        return token.balanceOf(address(this));
    }
}
