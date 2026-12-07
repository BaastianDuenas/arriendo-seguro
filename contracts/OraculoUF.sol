// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title OraculoUF
 * @notice Oraculo que publica en la blockchain el valor de la Unidad de Fomento (UF)
 *         en pesos chilenos. La blockchain no puede consultar internet por si sola:
 *         un "nodo oraculo" (cuenta autorizada) lee el valor del mundo real
 *         (Banco Central / mindicador.cl) y lo escribe aqui.
 * @dev    Valor con 2 decimales: 3950012 = $39.500,12.
 *         En produccion se reemplazaria por Chainlink Functions (red de nodos
 *         descentralizada) consultando la API del Banco Central de Chile.
 *         Mitigaciones incluidas: lista de fuentes autorizadas y "circuit breaker"
 *         que rechaza variaciones mayores al 5% entre actualizaciones.
 */
contract OraculoUF is Ownable {
    uint256 public constant VARIACION_MAX_BPS = 500; // 5,00 %

    uint256 private valorUF;       // CLP x 100
    uint256 private actualizadoEn; // timestamp de la ultima actualizacion

    mapping(address => bool) public actualizadores;

    event UFActualizada(uint256 valor, uint256 timestamp, address indexed fuente);
    event ActualizadorCambiado(address indexed cuenta, bool autorizado);

    constructor(uint256 valorInicial) Ownable(msg.sender) {
        require(valorInicial > 0, "Valor inicial invalido");
        actualizadores[msg.sender] = true;
        valorUF = valorInicial;
        actualizadoEn = block.timestamp;
        emit UFActualizada(valorInicial, block.timestamp, msg.sender);
    }

    function setActualizador(address cuenta, bool autorizado) external onlyOwner {
        actualizadores[cuenta] = autorizado;
        emit ActualizadorCambiado(cuenta, autorizado);
    }

    /// @notice Publica un nuevo valor de UF (solo fuentes autorizadas).
    function actualizarUF(uint256 nuevoValor) external {
        require(actualizadores[msg.sender], "No autorizado");
        require(nuevoValor > 0, "Valor invalido");

        uint256 diferencia = nuevoValor > valorUF ? nuevoValor - valorUF : valorUF - nuevoValor;
        require(
            diferencia * 10000 <= valorUF * VARIACION_MAX_BPS,
            "Variacion sobre 5%: posible dato erroneo"
        );

        valorUF = nuevoValor;
        actualizadoEn = block.timestamp;
        emit UFActualizada(nuevoValor, block.timestamp, msg.sender);
    }

    /// @return valor UF en CLP x 100
    /// @return fecha timestamp de la ultima actualizacion
    function obtenerUF() external view returns (uint256 valor, uint256 fecha) {
        return (valorUF, actualizadoEn);
    }
}
