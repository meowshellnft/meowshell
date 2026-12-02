// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {ERC721} from "solady/tokens/ERC721.sol";
import {ERC2981} from "solady/tokens/ERC2981.sol";
import {Ownable} from "solady/auth/Ownable.sol";
import {SSTORE2} from "solady/utils/SSTORE2.sol";
import {Base64} from "solady/utils/Base64.sol";
import {LibString} from "solady/utils/LibString.sol";
import {DynamicBufferLib} from "solady/utils/DynamicBufferLib.sol";
import {MerkleProofLib} from "solady/utils/MerkleProofLib.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";

/// @title Meowshell
/// @notice Fully on-chain ERC-721 of 2,222 unique 40×40 cat busts (v8).
///         One SSTORE2 art blob holds compressed layers, a uint32 catalog,
///         and English labels. Mint is sequential and does not store traits:
///         a token's catalog slot is a locked affine permutation of tokenId,
///         revealed from a future block hash after `commitShuffle` so the
///         owner cannot snipe rares during mint. tokenURI is a placeholder
///         until `lockShuffle`. Ownership is ERC721A-style (one slot per batch).
///         tokenURI emits a crisp 40×40 viewBox SVG with per-color scanline patterns.
///         Holders can burn cats for sparks (`burnForSparks`, flat `burnFee` per call); a cat's level (0..6) only
///         swaps palette colors (body = level color, traits = unlocked colors), never geometry.
contract Meowshell is ERC721, ERC2981, Ownable {
    using DynamicBufferLib for DynamicBufferLib.DynamicBuffer;
    using LibString for uint256;

    uint256 public constant CAN = 40;
    uint256 public constant N_LAYERS = 64;
    uint256 public constant PACK_SPACE = 1_969_228_800;

    uint256 public constant MAX_SUPPLY = 2222;
    uint256 public constant RESERVE = 111;
    uint256 public constant FREE_ALLOC = 250;
    uint256 public constant ALLOWLIST_ALLOC = 1111;
    uint256 public constant PUBLIC_ALLOC = 750;

    uint256 public constant ALLOWLIST_PRICE = 0.003 ether;
    uint256 public constant PUBLIC_PRICE = 0.008 ether;

    uint256 public constant FREE_WALLET_LIMIT = 1;
    uint256 public constant ALLOWLIST_WALLET_LIMIT = 2;
    uint256 public constant PUBLIC_WALLET_LIMIT = 5;

    uint96 public constant ROYALTY_BPS = 500;

    uint8 internal constant KIND_EMPTY = 0;
    uint8 internal constant KIND_BBOX = 1;
    uint8 internal constant KIND_RLE = 2;
    uint8 internal constant IRIS_A = 254;
    uint8 internal constant IRIS_B = 255;

    enum Phase {
        Closed,
        Free,
        Allowlist,
        Public,
        Ended
    }


    // [0..160) art pointer, [160..176) catalogOff, [176..192) labelsOff, [192..200) nPal
    uint256 private _artSlot;

    // [0..16) mul, [16..32) off, [32] initialized
    uint256 private _shuffle;

    /// @notice Future block whose hash seeds the catalog permutation.
    uint64 public shuffleRevealBlock;

    // [176..192) mintedFree, [192..208) mintedAllowlist, [208..224) mintedPublic, [224..240) mintedReserve
    // (low 160 bits unused; we keep the same shift layout as v4 for the counters)
    uint256 private _mintCounts;

    /// @dev [0..64) start, [64..128) freeEnd, [128..192) wlEnd, [192..256) publicEnd
    uint256 private _schedule;

    bytes32 public freeRoot;
    bytes32 public allowlistRoot;

    /// @dev Packed per-wallet counts: free [0..8), allowlist [8..16), public [16..24).
    mapping(address => uint256) private _walletMints;

    error ArtNotSet();
    error ArtAlreadySet();
    error InvalidArt();
    error InvalidTraits();
    error InvalidSchedule();
    error InvalidQty();
    error InvalidProof();
    error InvalidRecipient();
    error WrongPhase();
    error WalletLimit();
    error AllocExceeded();
    error SoldOut();
    error WrongPrice();
    error NothingToWithdraw();
    error ShuffleLocked();
    error ShuffleNotReady();

    event ArtSet(address art);
    event ShuffleSet(uint16 mul, uint16 off);
    event ShuffleCommitted(uint64 revealBlock);
    event MerkleRootsSet(bytes32 freeRoot, bytes32 allowlistRoot);
    event ScheduleSet(uint64 start, uint64 freeEnd, uint64 allowlistEnd, uint64 publicEnd);
    event Withdraw(address indexed to, uint256 amount);

    constructor() {
        _initializeOwner(msg.sender);
        _setDefaultRoyalty(msg.sender, ROYALTY_BPS);
    }

    function name() public pure override returns (string memory) {
        return "Meowshell";
    }

    function symbol() public pure override returns (string memory) {
        return "MEOW";
    }

    function supportsInterface(bytes4 id) public view override(ERC721, ERC2981) returns (bool) {
        return ERC721.supportsInterface(id) || ERC2981.supportsInterface(id);
    }

    function totalSupply() public view returns (uint256) {
        return uint16(_mintCounts >> 160) - burnedCount;
    }

    // ---- Sparks: burn cats to level up another (v7; flat burn fee since v8) ----
    mapping(uint256 => uint256) public sparks;
    uint256 public burnedCount;
    event Sparked(uint256 indexed target, uint256 burned, uint256 total);
    error NotTokenOwner();
    error SelfBurn();

    /// @notice Flat fee in wei per burnForSparks call (per transaction, not per cat).
    ///         Accrues in the contract; the owner sends it to the treasury with withdraw(to).
    uint256 public burnFee = 0.0006 ether;

    function setBurnFee(uint256 fee) external onlyOwner {
        burnFee = fee;
    }

    /// @notice Burns `ids` (all owned by the caller) and credits their sparks to `target`.
    ///         Each burned cat is worth 1 spark plus the sparks it carried. Irreversible.
    ///         msg.value must equal burnFee (one fee per call, whatever the number of cats).
    function burnForSparks(uint256[] calldata ids, uint256 target) external payable {
        if (msg.value != burnFee) revert WrongPrice();
        if (ids.length == 0) revert InvalidQty();
        if (ownerOf(target) != msg.sender) revert NotTokenOwner();
        uint256 add;
        for (uint256 i; i < ids.length; ++i) {
            uint256 id = ids[i];
            if (id == target) revert SelfBurn();
            if (ownerOf(id) != msg.sender) revert NotTokenOwner();
            add += 1 + sparks[id];
            delete sparks[id];
            _burn(id);
        }
        burnedCount += ids.length;
        uint256 t = sparks[target] + add;
        sparks[target] = t;
        emit Sparked(target, ids.length, t);
    }

    /// @notice Level of a token: 0 = green (mint). Levels 1..6 at 1, 2, 4, 8, 16, 32 sparks.
    function levelOf(uint256 id) public view returns (uint256 l) {
        uint256 s = sparks[id];
        while (l < 6 && s >= (1 << l)) { unchecked { ++l; } }
    }

    /// @dev Phosphor colors, 24 bits each, slot 0..8: green, blue, white, red, pink, gold
    ///      (level colors 0..5), then violet, magenta, cyan (prism bands).
    uint256 internal constant _TINTS = 0x33e6ffff4fd89a6bffffd84dffa3d1ff4040eef3ff4da6ff33ff66;

    function _rgb(uint256 slot, uint256 k) internal pure returns (uint8, uint8, uint8) {
        uint256 c = _TINTS >> (slot * 24);
        return (uint8(((c >> 16 & 0xff) * k) / 255), uint8(((c >> 8 & 0xff) * k) / 255), uint8(((c & 0xff) * k) / 255));
    }

    function _isGreen(uint8 r, uint8 g, uint8 b) internal pure returns (bool) {
        return uint256(g) > 2 * uint256(r) && uint256(g) > 2 * uint256(b);
    }

    /// @dev Body greens take the level color (brightness kept from the green channel).
    function _tint(uint8 r, uint8 g, uint8 b, uint256 lvl) internal pure returns (uint8, uint8, uint8) {
        if (lvl == 0 || !_isGreen(r, g, b)) return (r, g, b);
        if (lvl < 6) return _rgb(lvl, g);
        // Prism: hue band picked by brightness (gold, magenta, cyan, violet).
        return _rgb(g >= 0xe0 ? 5 : g >= 0xc0 ? 7 : g >= 0xa0 ? 8 : 6, 255);
    }

    /// @dev Trait greens (canvas value >= 128 = 128 + (tag-1)*16 + shade) pick one of the
    ///      unlocked colors 0..lvl per trait group, seeded by the art id; the body color is
    ///      only used darker (60%) so traits stay distinct from the body.
    function _traitRGB(uint256 v, uint256 seed, uint256 lvl) internal pure returns (uint8, uint8, uint8) {
        uint256 c = (seed + ((v - 128) >> 4)) % (lvl + 1);
        uint256 k = (v & 15) * 17;
        if (c == lvl) k = (k * 3) / 5;
        return _rgb(c, k);
    }

    function _layerTag(uint256 L) internal pure returns (uint256) {
        if (L == 2) return 1; // frame
        if (L < 3 || L > 63) return 0;
        if (L < 15) return 2; // clothing
        if (L < 25) return 3; // headwear
        if (L < 38) return 0; // hair, mouth: body
        if (L < 40) return 5; // accessory
        if (L < 45) return 4; // collar
        if (L < 49) return 6; // prop
        if (L < 56) return 7; // glasses
        if (L < 61) return 0; // eyes: body
        return 8; // sparkles
    }

    function artPointer() public view returns (address) {
        return address(uint160(_artSlot));
    }

    function mintedFree() public view returns (uint256) {
        return uint16(_mintCounts >> 176);
    }

    function mintedAllowlist() public view returns (uint256) {
        return uint16(_mintCounts >> 192);
    }

    function mintedPublic() public view returns (uint256) {
        return uint16(_mintCounts >> 208);
    }

    function mintedReserve() public view returns (uint256) {
        return uint16(_mintCounts >> 224);
    }

    function schedule()
        public
        view
        returns (uint64 start, uint64 freeEnd, uint64 allowlistEnd, uint64 publicEnd)
    {
        uint256 s = _schedule;
        start = uint64(s);
        freeEnd = uint64(s >> 64);
        allowlistEnd = uint64(s >> 128);
        publicEnd = uint64(s >> 192);
    }

    function phase() public view returns (Phase) {
        (uint64 start, uint64 freeEnd, uint64 allowlistEnd, uint64 publicEnd) = schedule();
        if (start == 0 || block.timestamp < start) return Phase.Closed;
        if (block.timestamp < freeEnd) return Phase.Free;
        if (block.timestamp < allowlistEnd) return Phase.Allowlist;
        if (block.timestamp < publicEnd) return Phase.Public;
        return Phase.Ended;
    }

    function packedTraits(uint256 id) public view returns (uint32) {
        if (!_exists(id)) revert TokenDoesNotExist();
        return catalogAt(shuffleOf(id));
    }

    function walletMints(address account)
        public
        view
        returns (uint256 freeAmt, uint256 allowlistAmt, uint256 publicAmt)
    {
        uint256 w = _walletMints[account];
        freeAmt = uint8(w);
        allowlistAmt = uint8(w >> 8);
        publicAmt = uint8(w >> 16);
    }

    function allowlistCap() public view returns (uint256) {
        return ALLOWLIST_ALLOC + (FREE_ALLOC - mintedFree());
    }

    function publicCap() public view returns (uint256) {
        return PUBLIC_ALLOC + (ALLOWLIST_ALLOC + FREE_ALLOC - mintedFree() - mintedAllowlist());
    }

    function shuffleParams() public view returns (uint16 mul, uint16 off, bool set_) {
        uint256 s = _shuffle;
        mul = uint16(s);
        off = uint16(s >> 16);
        set_ = s != 0;
    }

    /// @notice Affine catalog index of `tokenId` (1-based): (mul * (id-1) + off) % 2222.
    function shuffleOf(uint256 tokenId) public view returns (uint256) {
        uint256 s = _shuffle;
        if (s == 0) revert ShuffleLocked();
        unchecked {
            return (uint256(uint16(s)) * (tokenId - 1) + uint256(uint16(s >> 16))) % MAX_SUPPLY;
        }
    }

    /// @notice Upload the single art blob (layers + catalog + labels). Callable once.
    function setArt(bytes memory art) external onlyOwner {
        if (address(uint160(_artSlot)) != address(0)) revert ArtAlreadySet();
        (uint16 catalogOff, uint16 labelsOff, uint8 nPal) = _validateArt(art);
        address ptr = SSTORE2.write(art);
        _artSlot = uint256(uint160(ptr)) | (uint256(catalogOff) << 160) | (uint256(labelsOff) << 176)
            | (uint256(nPal) << 192);
        emit ArtSet(ptr);
    }

    /// @notice Commit to lock the catalog permutation from the hash of a future
    ///         block. `delayBlocks` must be at least 1. After that block is mined,
    ///         anyone may call `lockShuffle` while the hash is still available
    ///         (the next 256 blocks). Call this after the mint (including the
    ///         owner reserve) so nobody, including the owner, can snipe known
    ///         rares. If the 256-block window is missed, the owner can commit again.
    function commitShuffle(uint32 delayBlocks) external onlyOwner {
        if (_shuffle != 0) revert ShuffleLocked();
        if (delayBlocks == 0) revert InvalidSchedule();
        uint64 prev = shuffleRevealBlock;
        if (prev != 0 && block.number <= prev) revert ShuffleLocked();
        if (prev != 0 && blockhash(prev) != 0) revert ShuffleLocked();
        uint64 target = uint64(block.number) + uint64(delayBlocks);
        shuffleRevealBlock = target;
        emit ShuffleCommitted(target);
    }

    /// @notice Lock the permutation from the committed block hash. Callable by anyone.
    function lockShuffle() external {
        if (_shuffle != 0) revert ShuffleLocked();
        uint64 target = shuffleRevealBlock;
        if (target == 0 || block.number <= target) revert ShuffleNotReady();
        bytes32 h = blockhash(target);
        if (h == 0) revert ShuffleNotReady();
        _installShuffle(uint256(keccak256(abi.encodePacked(h, address(this), target))));
    }

    function setMerkleRoots(bytes32 freeRoot_, bytes32 allowlistRoot_) external onlyOwner {
        freeRoot = freeRoot_;
        allowlistRoot = allowlistRoot_;
        emit MerkleRootsSet(freeRoot_, allowlistRoot_);
    }

    function setSchedule(uint64 start, uint64 freeEnd, uint64 allowlistEnd, uint64 publicEnd)
        external
        onlyOwner
    {
        if (!(start > 0 && start <= freeEnd && freeEnd <= allowlistEnd && allowlistEnd <= publicEnd))
        {
            revert InvalidSchedule();
        }
        _schedule = uint256(start) | (uint256(freeEnd) << 64) | (uint256(allowlistEnd) << 128)
            | (uint256(publicEnd) << 192);
        emit ScheduleSet(start, freeEnd, allowlistEnd, publicEnd);
    }

    function setRoyalty(address receiver, uint96 feeBps) external onlyOwner {
        _setDefaultRoyalty(receiver, feeBps);
    }

    function withdraw(address to) external onlyOwner {
        if (to == address(0)) revert InvalidRecipient();
        uint256 amount = address(this).balance;
        if (amount == 0) revert NothingToWithdraw();
        SafeTransferLib.safeTransferETH(to, amount);
        emit Withdraw(to, amount);
    }

    function mintFree(bytes32[] calldata proof) external {
        if (phase() != Phase.Free) revert WrongPhase();
        if (!_verify(freeRoot, proof, msg.sender)) revert InvalidProof();
        uint256 w = _walletMints[msg.sender];
        if (uint8(w) >= FREE_WALLET_LIMIT) revert WalletLimit();
        if (mintedFree() >= FREE_ALLOC) revert AllocExceeded();
        _walletMints[msg.sender] = w + 1;
        _mintTo(msg.sender, 1, 176);
    }

    function mintAllowlist(bytes32[] calldata proof, uint256 qty) external payable {
        if (phase() != Phase.Allowlist) revert WrongPhase();
        if (qty == 0) revert InvalidQty();
        if (!_verify(allowlistRoot, proof, msg.sender)) revert InvalidProof();
        uint256 w = _walletMints[msg.sender];
        uint256 used = uint8(w >> 8);
        if (used + qty > ALLOWLIST_WALLET_LIMIT) revert WalletLimit();
        if (mintedAllowlist() + qty > allowlistCap()) revert AllocExceeded();
        if (msg.value != ALLOWLIST_PRICE * qty) revert WrongPrice();
        _walletMints[msg.sender] = w + (qty << 8);
        _mintTo(msg.sender, qty, 192);
    }

    function mintPublic(uint256 qty) external payable {
        if (phase() != Phase.Public) revert WrongPhase();
        if (qty == 0) revert InvalidQty();
        uint256 w = _walletMints[msg.sender];
        uint256 used = uint8(w >> 16);
        if (used + qty > PUBLIC_WALLET_LIMIT) revert WalletLimit();
        if (mintedPublic() + qty > publicCap()) revert AllocExceeded();
        if (msg.value != PUBLIC_PRICE * qty) revert WrongPrice();
        _walletMints[msg.sender] = w + (qty << 16);
        _mintTo(msg.sender, qty, 208);
    }

    function mintReserve(address to, uint256 qty) external onlyOwner {
        if (to == address(0)) revert InvalidRecipient();
        if (qty == 0) revert InvalidQty();
        if (phase() != Phase.Ended) {
            if (mintedReserve() + qty > RESERVE) revert AllocExceeded();
        }
        _mintTo(to, qty, 224);
    }

    function _description() internal pure returns (string memory) {
        return "Meowshell is a fully on-chain collection of 2,222 unique cute cat busts, drawn in an MS-DOS green terminal style.";
    }

    function contractURI() public pure returns (string memory) {
        return string.concat(
            "data:application/json;base64,",
            Base64.encode(
                bytes(
                    string.concat(
                        '{"name":"Meowshell","description":"',
                        _description(),
                        '","external_link":"https://meowshell.com"}'
                    )
                )
            )
        );
    }

    function tokenURI(uint256 id) public view override returns (string memory) {
        if (!_exists(id)) revert TokenDoesNotExist();
        if (_shuffle == 0) {
            return string.concat(
                "data:application/json;utf8,",
                '{"name":"Meowshell #',
                id.toString(),
                '","description":"',
                _description(),
                ' Unrevealed.","image":"data:image/svg+xml;utf8,',
                "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 40 40' width='400' height='400' shape-rendering='crispEdges'>",
                "<rect width='40' height='40' fill='#08090b'/>",
                "<text x='20' y='23' text-anchor='middle' font-size='8' fill='#33ff66' font-family='monospace'>?</text>",
                "</svg>\"}"
            );
        }
        uint256 slot = _artSlot;
        address ptr = address(uint160(slot));
        if (ptr == address(0)) revert ArtNotSet();
        bytes memory blob = SSTORE2.read(ptr);
        uint32 packed = _catalogIn(blob, uint16(slot >> 160), shuffleOf(id));
        uint256 lvl = levelOf(id);
        string memory svg = _render(packed, blob, lvl);
        string memory image = string.concat("data:image/svg+xml;base64,", Base64.encode(bytes(svg)));
        string memory json = string.concat(
            '{"name":"Meowshell #',
            id.toString(),
            '","description":"',
            _description(),
            '","image":"',
            image,
            '","animation_url":"',
            image,
            '","attributes":',
            _attributesJson(packed, blob, lvl),
            "}"
        );
        return string.concat("data:application/json;utf8,", json);
    }

    function renderSVGOf(uint256 id) external view returns (string memory) {
        if (!_exists(id)) revert TokenDoesNotExist();
        return renderSVG(catalogAt(shuffleOf(id)), levelOf(id));
    }

    function renderSVG(uint32 packed, uint256 lvl) public view returns (string memory) {
        address ptr = address(uint160(_artSlot));
        if (ptr == address(0)) revert ArtNotSet();
        return _render(packed, SSTORE2.read(ptr), lvl);
    }

    function _render(uint32 packed, bytes memory blob, uint256 lvl) internal pure returns (string memory) {
        if (uint256(packed) >= PACK_SPACE) revert InvalidTraits();
        bytes memory canvas = _compose(packed, blob, lvl != 0 && lvl < 6);

        bytes memory used = new bytes(256);
        for (uint256 i; i < CAN * CAN; ++i) {
            uint8 idx = uint8(canvas[i]);
            if (idx != 0) used[idx] = 0x01;
        }

        DynamicBufferLib.DynamicBuffer memory buf;
        buf.p(
            bytes(
                '<svg xmlns="http://www.w3.org/2000/svg" width="400" height="400" viewBox="0 0 40 40" shape-rendering="crispEdges">\n  <defs>\n'
            )
        );
        for (uint256 idx = 1; idx < 256; ++idx) {
            if (used[idx] == 0) continue;
            uint8 r; uint8 g; uint8 b;
            if (idx > 127) {
                (r, g, b) = _traitRGB(idx, packed, lvl);
            } else {
                (r, g, b) = _paletteRGB(blob, uint8(idx));
                if (r == 0 && g == 0 && b == 0) continue;
                (r, g, b) = _tint(r, g, b, lvl);
            }
            buf.p(
                abi.encodePacked(
                    '    <pattern id="p',
                    idx.toString(),
                    '" width="1" height="1" patternUnits="userSpaceOnUse">\n      <rect width="1" height="1" fill="',
                    _hexColor(r, g, b),
                    '"/>\n'
                )
            );
            if (!(r == 8 && g == 9 && b == 11)) {
                buf.p(
                    abi.encodePacked(
                        '      <rect y="0.9" width="1" height="0.1" fill="',
                        _hexColor(
                            uint8((uint256(r) * 78) / 100),
                            uint8((uint256(g) * 78) / 100),
                            uint8((uint256(b) * 78) / 100)
                        ),
                        '"/>\n'
                    )
                );
            }
            buf.p("    </pattern>\n");
        }
        buf.p('  </defs>\n  <rect width="40" height="40" fill="#000000"/>\n');

        for (uint256 y; y < CAN; ++y) {
            uint256 x;
            while (x < CAN) {
                uint8 idx = uint8(canvas[y * CAN + x]);
                if (idx == 0) {
                    unchecked {
                        ++x;
                    }
                    continue;
                }
                (uint8 r, uint8 g, uint8 b) = idx > 127 ? (1, 1, 1) : _paletteRGB(blob, idx);
                if (r == 0 && g == 0 && b == 0) {
                    unchecked {
                        ++x;
                    }
                    continue;
                }
                uint256 w = 1;
                while (x + w < CAN && uint8(canvas[y * CAN + x + w]) == idx) {
                    unchecked {
                        ++w;
                    }
                }
                uint256 h = 1;
                bool done;
                while (y + h < CAN && !done) {
                    for (uint256 dx; dx < w; ++dx) {
                        if (uint8(canvas[(y + h) * CAN + x + dx]) != idx) {
                            done = true;
                            break;
                        }
                    }
                    if (!done) {
                        unchecked {
                            ++h;
                        }
                    }
                }
                for (uint256 dy; dy < h; ++dy) {
                    for (uint256 dx; dx < w; ++dx) {
                        canvas[(y + dy) * CAN + x + dx] = 0;
                    }
                }
                buf.p(
                    abi.encodePacked(
                        '  <rect x="',
                        x.toString(),
                        '" y="',
                        y.toString(),
                        '" width="',
                        w.toString(),
                        '" height="',
                        h.toString(),
                        '" fill="url(#p',
                        uint256(idx).toString(),
                        ')"/>\n'
                    )
                );
                unchecked {
                    x += w;
                }
            }
        }
        buf.p("</svg>\n");
        return buf.s();
    }

    function fields(uint32 packed) external pure returns (uint8[11] memory) {
        return _fields(packed);
    }

    function catalogAt(uint256 i) public view returns (uint32) {
        uint256 slot = _artSlot;
        address ptr = address(uint160(slot));
        if (ptr == address(0)) revert ArtNotSet();
        return _catalogIn(SSTORE2.read(ptr), uint16(slot >> 160), i);
    }

    function _catalogIn(bytes memory blob, uint256 catalogOff, uint256 i)
        internal
        pure
        returns (uint32 packed)
    {
        if (i >= MAX_SUPPLY) revert InvalidTraits();
        uint256 off = catalogOff + i * 4;
        packed = (uint32(uint8(blob[off])) << 24) | (uint32(uint8(blob[off + 1])) << 16)
            | (uint32(uint8(blob[off + 2])) << 8) | uint32(uint8(blob[off + 3]));
    }

    // -------------------------------------------------------------------------
    // internals
    // -------------------------------------------------------------------------

    function _mintTo(address to, uint256 qty, uint256 countShift) internal {
        if (address(uint160(_artSlot)) == address(0)) revert ArtNotSet();
        uint256 supply = uint16(_mintCounts >> 160);
        if (supply + qty > MAX_SUPPLY) revert SoldOut();
        uint256 start = supply + 1;
        uint256 end = supply + qty;
        // one SSTORE: phase counter + totalSupply
        _mintCounts += (qty << countShift) + (qty << 160);
        for (uint256 id = start; id <= end;) {
            _mint(to, id);
            unchecked {
                ++id;
            }
        }
    }

    function _installShuffle(uint256 seed) internal {
        uint256 n = MAX_SUPPLY;
        uint256 m = seed % n;
        if (m == 0) m = 1;
        while (_gcd(m, n) != 1) {
            unchecked {
                ++m;
            }
            if (m >= n) m = 1;
        }
        uint256 off = uint256(keccak256(abi.encodePacked(seed, uint256(1)))) % n;
        _shuffle = m | (off << 16) | (uint256(1) << 32);
        emit ShuffleSet(uint16(m), uint16(off));
    }

    function _gcd(uint256 a, uint256 b) internal pure returns (uint256) {
        while (b != 0) {
            (a, b) = (b, a % b);
        }
        return a;
    }

    function _verify(bytes32 root, bytes32[] calldata proof, address account)
        internal
        pure
        returns (bool)
    {
        if (root == bytes32(0)) return false;
        return MerkleProofLib.verifyCalldata(proof, root, keccak256(abi.encodePacked(account)));
    }

    function _isCovering(uint8 hat) internal pure returns (bool) {
        return ((0x47E >> hat) & 1) != 0;
    }

    function _u16(bytes memory data, uint256 i) internal pure returns (uint256) {
        return (uint256(uint8(data[i])) << 8) | uint8(data[i + 1]);
    }

    function _nLayersOff(bytes memory blob) internal pure returns (uint256) {
        uint256 nPal = uint8(blob[4]);
        return 5 + nPal * 3 + nPal + 18;
    }

    function _layerOffset(bytes memory blob, uint256 layerIndex) internal pure returns (uint256) {
        uint256 base = _nLayersOff(blob) + 6; // after n_layers, catalogOff, labelsOff
        return _u16(blob, base + layerIndex * 2);
    }

    function _paletteRGB(bytes memory blob, uint8 idx)
        internal
        pure
        returns (uint8 r, uint8 g, uint8 b)
    {
        uint256 p = 5 + (uint256(idx) - 1) * 3;
        r = uint8(blob[p]);
        g = uint8(blob[p + 1]);
        b = uint8(blob[p + 2]);
    }

    /// @dev f: 0 bg, 1 clothing, 2 eyes, 3 hat, 4 hair, 5 mouth, 6 acc, 7 collar, 8 prop, 9 glasses, 10 tier
    function _fields(uint32 packed) internal pure returns (uint8[11] memory f) {
        uint256 t = packed;
        f[10] = uint8(t % 5);
        t /= 5;
        f[9] = uint8(t % 7);
        t /= 7;
        f[8] = uint8(t % 5);
        t /= 5;
        f[7] = uint8(t % 6);
        t /= 6;
        f[6] = uint8(t % 4);
        t /= 4;
        f[5] = uint8(t % 8);
        t /= 8;
        f[4] = uint8(t % 6);
        t /= 6;
        f[3] = uint8(t % 11);
        t /= 11;
        f[2] = uint8(t % 37);
        t /= 37;
        f[1] = uint8(t % 12);
        t /= 12;
        f[0] = uint8(t);
    }

    function _compose(uint32 packed, bytes memory blob, bool on) internal pure returns (bytes memory canvas) {
        uint8[11] memory f = _fields(packed);
        canvas = new bytes(CAN * CAN);
        bytes memory character = new bytes(CAN * CAN);

        if (f[0] == 1) _apply(canvas, blob, 2, character, 0, 0, 1, on);
        _apply(canvas, blob, 0, character, 0, 0, 0, on);
        if (_isCovering(f[3])) {
            _apply(canvas, blob, 1, character, 0, 0, 2, on);
        } else if (f[4] > 0) {
            _apply(canvas, blob, 24 + f[4], character, 0, 0, 0, on);
        }
        _apply(canvas, blob, 3 + f[1], character, 0, 0, 0, on);
        if (f[7] > 0) _apply(canvas, blob, 39 + f[7], character, 0, 0, 0, on);
        if (f[6] == 1 || f[6] == 3) _apply(canvas, blob, 38, character, 0, 0, 0, on);
        if (f[6] == 2 || f[6] == 3) _apply(canvas, blob, 39, character, 0, 0, 0, on);
        if (f[2] == 0) {
            _apply(canvas, blob, 56, character, 0, 0, 0, on);
        } else {
            uint256 nPal = uint8(blob[4]);
            uint256 irisOff = 5 + nPal * 3 + nPal;
            uint256 color = (uint256(f[2]) - 1) % 9;
            uint8 ia = uint8(blob[irisOff + color * 2]);
            uint8 ib = uint8(blob[irisOff + color * 2 + 1]);
            _apply(canvas, blob, 57 + (uint256(f[2]) - 1) / 9, character, ia, ib, 0, on);
        }
        if (f[9] >= 4) _apply(canvas, blob, 55, character, 0, 0, 3, on);
        if (f[9] > 0) _apply(canvas, blob, 48 + f[9], character, 0, 0, 0, on);
        _apply(canvas, blob, 30 + f[5], character, 0, 0, 0, on);
        if (f[8] > 0) _apply(canvas, blob, 44 + f[8], character, 0, 0, 0, on);
        if (f[3] > 0) _apply(canvas, blob, 14 + f[3], character, 0, 0, 0, on);
        if (f[10] >= 2) _apply(canvas, blob, 59 + f[10], character, 0, 0, 4, on);
    }

    function _apply(
        bytes memory dest,
        bytes memory blob,
        uint256 layerIndex,
        bytes memory character,
        uint8 irisA,
        uint8 irisB,
        uint8 mode,
        bool on
    ) internal pure {
        if (on) mode |= uint8(_layerTag(layerIndex) << 3);
        uint256 off = _layerOffset(blob, layerIndex);
        uint8 kind = uint8(blob[off]);
        if (kind == KIND_EMPTY) return;
        if (kind == KIND_BBOX) {
            uint256 x = uint8(blob[off + 1]);
            uint256 y = uint8(blob[off + 2]);
            uint256 w = uint8(blob[off + 3]);
            uint256 h = uint8(blob[off + 4]);
            uint256 base = off + 5;
            uint256 i;
            for (uint256 dy; dy < h; ++dy) {
                for (uint256 dx; dx < w; ++dx) {
                    uint8 idx = uint8(blob[base + i]);
                    unchecked {
                        ++i;
                    }
                    if (idx == 0) continue;
                    _stamp(dest, blob, (y + dy) * CAN + (x + dx), idx, character, irisA, irisB, mode);
                }
            }
            return;
        }
        uint256 cursor = off + 1;
        uint256 pix;
        while (pix < CAN * CAN) {
            uint256 cnt = uint8(blob[cursor]);
            uint8 idx = uint8(blob[cursor + 1]);
            unchecked {
                cursor += 2;
            }
            if (idx != 0) {
                for (uint256 k; k < cnt; ++k) {
                    _stamp(dest, blob, pix + k, idx, character, irisA, irisB, mode);
                }
            }
            unchecked {
                pix += cnt;
            }
        }
    }

    function _stamp(
        bytes memory dest,
        bytes memory blob,
        uint256 pix,
        uint8 idx,
        bytes memory character,
        uint8 irisA,
        uint8 irisB,
        uint8 mode
    ) internal pure {
        uint256 tag = mode >> 3;
        mode &= 7;
        if (idx == IRIS_A) idx = irisA;
        else if (idx == IRIS_B) idx = irisB;
        if (mode == 2) {
            dest[pix] = 0;
            character[pix] = 0;
            return;
        }
        if (mode == 3) {
            uint8 cur = uint8(dest[pix]);
            if (cur == 0 || cur > 127) return;
            uint256 nPal = uint8(blob[4]);
            uint256 invOff = 5 + nPal * 3;
            dest[pix] = blob[invOff + (cur - 1)];
            return;
        }
        if (mode == 4 && character[pix] != 0) return;
        if (tag != 0) {
            (uint8 r, uint8 g, uint8 b) = _paletteRGB(blob, idx);
            if (_isGreen(r, g, b)) idx = uint8(128 + (tag - 1) * 16 + (g >> 4));
        }
        dest[pix] = bytes1(idx);
        if (mode == 0) character[pix] = 0x01;
    }

    function _validateArt(bytes memory data)
        internal
        pure
        returns (uint16 catalogOff, uint16 labelsOff, uint8 nPal)
    {
        if (data.length < 32) revert InvalidArt();
        if (
            uint8(data[0]) != 0x4d || uint8(data[1]) != 0x53 || uint8(data[2]) != 0x48
                || uint8(data[3]) != 0x39
        ) revert InvalidArt();
        nPal = uint8(data[4]);
        if (nPal == 0) revert InvalidArt();
        uint256 nlOff = 5 + uint256(nPal) * 3 + uint256(nPal) + 18;
        if (data.length < nlOff + 6) revert InvalidArt();
        if (_u16(data, nlOff) != N_LAYERS) revert InvalidArt();
        catalogOff = uint16(_u16(data, nlOff + 2));
        labelsOff = uint16(_u16(data, nlOff + 4));
        if (uint256(catalogOff) + MAX_SUPPLY * 4 != labelsOff) revert InvalidArt();
        if (labelsOff >= data.length) revert InvalidArt();
    }

    function _hexColor(uint8 r, uint8 g, uint8 b) internal pure returns (string memory) {
        bytes memory s = new bytes(7);
        s[0] = "#";
        s[1] = _hx(r >> 4);
        s[2] = _hx(r & 15);
        s[3] = _hx(g >> 4);
        s[4] = _hx(g & 15);
        s[5] = _hx(b >> 4);
        s[6] = _hx(b & 15);
        return string(s);
    }

    function _hx(uint8 v) internal pure returns (bytes1) {
        unchecked {
            return bytes1(v < 10 ? v + 48 : v + 87);
        }
    }

    function _label(bytes memory blob, uint256 group, uint256 index)
        internal
        view
        returns (string memory)
    {
        uint256 labelsOff = uint16(_artSlot >> 176);
        uint256 groupOff = labelsOff + _u16(blob, labelsOff + group * 2);
        uint256 n = uint8(blob[groupOff]);
        if (index >= n) revert InvalidTraits();
        uint256 p = groupOff + 1;
        for (uint256 i; i < index; ++i) {
            p += 1 + uint8(blob[p]);
        }
        uint256 len = uint8(blob[p]);
        bytes memory s = new bytes(len);
        for (uint256 i; i < len; ++i) {
            s[i] = blob[p + 1 + i];
        }
        return string(s);
    }

    function _attr(string memory k, string memory v) internal pure returns (string memory) {
        return string.concat('{"trait_type":"', k, '","value":"', v, '"}');
    }

    function _attributesJson(uint32 packed, bytes memory blob, uint256 lvl) internal view returns (string memory) {
        uint8[11] memory f = _fields(packed);
        DynamicBufferLib.DynamicBuffer memory buf;
        buf.p("[");
        for (uint256 i; i < 13; ++i) {
            if (i == 3 && f[2] == 0) continue;
            if (buf.data.length > 1) buf.p(",");
            uint256 valIdx;
            if (i == 2) {
                valIdx = f[2] == 0 ? 0 : 1 + (uint256(f[2]) - 1) / 9;
            } else if (i == 3) {
                valIdx = (uint256(f[2]) - 1) % 9;
            } else if (i < 2) {
                valIdx = f[i];
            } else if (i < 11) {
                valIdx = f[i - 1];
            } else {
                valIdx = f[10];
            }
            buf.p(bytes(_attr(_label(blob, 0, i), _label(blob, i + 1, valIdx))));
        }
        buf.p(bytes(string.concat(',{"trait_type":"Level","value":', lvl.toString(), "}")));
        buf.p("]");
        return buf.s();
    }
}
