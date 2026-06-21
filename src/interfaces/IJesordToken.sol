// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IJesordToken {
    function usdToJsd(uint256 usdAmount) external view returns (uint256);
    function jsdToUsd(uint256 jsdAmount) external view returns (uint256);
    function getRealEstateIndex() external view returns (uint256);
    function balanceOf(address account) external view returns (uint256);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    // IJesordToken.sol
    function syncTreasury(address newTreasury) external;
}
