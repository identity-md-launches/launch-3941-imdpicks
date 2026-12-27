// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title IMDPicks (IMDPICKS)
/// @notice A fixed-supply ERC-20. The whole supply, 1,000,000,000 tokens with 18 decimals, is minted once to
/// the deployer in the constructor. Nothing can mint more afterwards.
/// @dev Deliberately plain: no owner, no roles, no pause, no blacklist, no fee or burn on transfer, no
/// upgrade path and no external calls. Every transfer moves exactly the amount it names, so the launch
/// flows (distributor funding, pool seeding, claims and swaps) need no exemption list and the constructor
/// takes no arguments.
contract IMDPicks is ERC20 {
    /// @notice The whole supply in minor units: 1,000,000,000 * 10^18.
    uint256 public constant TOTAL_SUPPLY = 1_000_000_000 * 10 ** 18;

    /// @notice Mints `TOTAL_SUPPLY` to the deployer (`msg.sender`). This is the only mint there is.
    constructor() ERC20("IMDPicks", "IMDPICKS") {
        _mint(msg.sender, TOTAL_SUPPLY);
    }
}
