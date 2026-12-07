// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title CLPToken (CLPT)
 * @notice Token ERC-20 que simula una stablecoin anclada al peso chileno.
 *         1 CLPT = 1 CLP. Se usa para depositar la garantia de arriendo sin
 *         exponer a las partes a la volatilidad de ETH.
 * @dev    SOLO PARA TESTNET. La funcion faucet() permite que cualquiera obtenga
 *         saldo de prueba para la demo. En produccion seria una stablecoin
 *         emitida por una entidad regulada (con respaldo 1:1 en pesos).
 */
contract CLPToken is ERC20, Ownable {
    uint256 public constant MONTO_FAUCET = 2_000_000; // 2 millones de CLPT
    uint256 public constant ESPERA_FAUCET = 1 hours;

    mapping(address => uint256) public ultimoFaucet;

    constructor() ERC20("Peso Chileno Token", "CLPT") Ownable(msg.sender) {}

    /// @notice Sin decimales: 1 unidad = 1 peso.
    function decimals() public pure override returns (uint8) {
        return 0;
    }

    /// @notice Emision controlada por el dueno (simula al emisor de la stablecoin).
    function mint(address destino, uint256 monto) external onlyOwner {
        _mint(destino, monto);
    }

    /// @notice Entrega saldo de prueba (max. una vez por hora por cuenta).
    function faucet() external {
        require(
            block.timestamp >= ultimoFaucet[msg.sender] + ESPERA_FAUCET,
            "Faucet: espera 1 hora"
        );
        ultimoFaucet[msg.sender] = block.timestamp;
        _mint(msg.sender, MONTO_FAUCET);
    }
}
