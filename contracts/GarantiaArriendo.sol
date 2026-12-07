// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";

interface IOraculoUF {
    function obtenerUF() external view returns (uint256 valor, uint256 fecha);
}

/**
 * @title GarantiaArriendo — "ArriendoSeguro"
 * @notice Escrow descentralizado para la garantia (mes de garantia) de un arriendo.
 *         El dinero no queda en manos del arrendador: lo custodia este contrato
 *         y solo se libera segun reglas conocidas por ambas partes.
 *
 * Componentes exigidos por la pauta:
 *  - Participantes:          arrendador, arrendatario, inspector (arbitro)
 *  - Terminos y condiciones: monto en UF, fecha de termino, plazo de revision,
 *                            hash SHA-256 del contrato firmado en papel/PDF
 *  - Funciones:              crearAcuerdo, firmarYDepositar, aprobarDevolucion,
 *                            reportarDano, aceptarReclamo, resolverDisputa,
 *                            reclamarDevolucion, cancelarAcuerdo
 *  - Estado:                 Creado -> Activo -> (EnDisputa) -> Finalizado | Cancelado
 *  - Firma digital:          el arrendatario firma (ECDSA, EIP-191) el hash del
 *                            acuerdo; el contrato verifica la firma con ecrecover.
 *
 * Privacidad (Ley 19.628 / Ley 21.719): en la cadena NO se guardan nombres, RUT
 * ni el PDF; solo direcciones publicas y hashes.
 */
contract GarantiaArriendo is ReentrancyGuard {
    using SafeERC20 for IERC20;

    enum Estado { Creado, Activo, EnDisputa, Finalizado, Cancelado }

    struct Acuerdo {
        uint256 id;
        address arrendador;
        address arrendatario;
        address inspector;
        uint256 montoUF;              // UF x 100 (ej: 1500 = 15,00 UF)
        uint256 montoCLP;             // CLPT bloqueados (se fija al depositar)
        uint256 valorUFDeposito;      // valor UF usado (CLP x 100)
        uint256 fechaTermino;         // fin del arriendo (timestamp)
        uint256 plazoRevision;        // segundos que tiene el arrendador para reclamar danos
        bytes32 hashContrato;         // SHA-256 del contrato de arriendo (PDF)
        bytes32 hashEvidencia;        // SHA-256 de fotos/informe de danos
        uint256 montoReclamado;       // CLPT reclamados por danos
        uint256 pagadoArrendador;     // resultado final
        uint256 devueltoArrendatario; // resultado final
        Estado estado;
    }

    uint256 public constant ANTIGUEDAD_MAX_UF = 7 days;

    IERC20 public immutable token;
    IOraculoUF public immutable oraculo;

    uint256 public totalAcuerdos;
    mapping(uint256 => Acuerdo) private acuerdos;
    mapping(address => uint256[]) private acuerdosPorParticipante;

    // ----------------------------------------------------------------- eventos
    event AcuerdoCreado(uint256 indexed id, address indexed arrendador, address indexed arrendatario, uint256 montoUF, bytes32 hashContrato);
    event GarantiaDepositada(uint256 indexed id, address indexed arrendatario, uint256 montoCLP, uint256 valorUF);
    event DanoReportado(uint256 indexed id, uint256 montoReclamado, bytes32 hashEvidencia);
    event DisputaResuelta(uint256 indexed id, address indexed resolutor, uint256 paraArrendador);
    event AcuerdoFinalizado(uint256 indexed id, uint256 pagadoArrendador, uint256 devueltoArrendatario);
    event AcuerdoCancelado(uint256 indexed id);

    // --------------------------------------------------------------- modifiers
    modifier existe(uint256 id) {
        require(id < totalAcuerdos, "Acuerdo inexistente");
        _;
    }

    modifier soloRol(address rol) {
        require(msg.sender == rol, "No tienes el rol requerido");
        _;
    }

    constructor(address token_, address oraculo_) {
        require(token_ != address(0) && oraculo_ != address(0), "Direcciones invalidas");
        token = IERC20(token_);
        oraculo = IOraculoUF(oraculo_);
    }

    // ============================================================ OPERACIONES

    /**
     * @notice 1) El arrendador propone el acuerdo. Su transaccion firmada con su
     *         llave privada es su firma digital.
     */
    function crearAcuerdo(
        address arrendatario,
        address inspector,
        uint256 montoUF,
        uint256 fechaTermino,
        uint256 plazoRevision,
        bytes32 hashContrato
    ) external returns (uint256 id) {
        require(arrendatario != address(0) && inspector != address(0), "Direccion vacia");
        require(
            arrendatario != msg.sender && inspector != msg.sender && inspector != arrendatario,
            "Los 3 participantes deben ser distintos"
        );
        require(montoUF > 0, "Monto invalido");
        require(fechaTermino > block.timestamp, "La fecha de termino debe ser futura");
        require(plazoRevision > 0, "Plazo de revision invalido");
        require(hashContrato != bytes32(0), "Falta el hash del contrato");

        id = totalAcuerdos++;
        Acuerdo storage a = acuerdos[id];
        a.id = id;
        a.arrendador = msg.sender;
        a.arrendatario = arrendatario;
        a.inspector = inspector;
        a.montoUF = montoUF;
        a.fechaTermino = fechaTermino;
        a.plazoRevision = plazoRevision;
        a.hashContrato = hashContrato;
        a.estado = Estado.Creado;

        acuerdosPorParticipante[msg.sender].push(id);
        acuerdosPorParticipante[arrendatario].push(id);
        acuerdosPorParticipante[inspector].push(id);

        emit AcuerdoCreado(id, msg.sender, arrendatario, montoUF, hashContrato);
    }

    /**
     * @notice Mensaje que el arrendatario debe firmar para aceptar los terminos.
     *         Incluye la direccion de este contrato y el chainId para evitar que
     *         la firma se reutilice en otro contrato o red (replay attack).
     */
    function mensajeAFirmar(uint256 id) public view existe(id) returns (bytes32) {
        Acuerdo storage a = acuerdos[id];
        return keccak256(
            abi.encodePacked(address(this), block.chainid, id, a.hashContrato, a.arrendatario, a.montoUF)
        );
    }

    /**
     * @notice 2) El arrendatario firma los terminos y deposita la garantia.
     *         El monto en CLPT se calcula con el valor de la UF del oraculo.
     *         Antes debe haber hecho token.approve(direccionDeEsteContrato, monto).
     */
    function firmarYDepositar(uint256 id, bytes calldata firma)
        external
        nonReentrant
        existe(id)
        soloRol(acuerdos[id].arrendatario)
    {
        Acuerdo storage a = acuerdos[id];
        require(a.estado == Estado.Creado, "El acuerdo no esta pendiente de firma");
        require(block.timestamp < a.fechaTermino, "El acuerdo ya vencio");

        // Verificacion de firma digital (criptografia asimetrica ECDSA secp256k1)
        bytes32 digest = MessageHashUtils.toEthSignedMessageHash(mensajeAFirmar(id));
        require(ECDSA.recover(digest, firma) == msg.sender, "Firma digital invalida");

        // Oraculo: valor actual de la UF
        (uint256 valorUF, uint256 fecha) = oraculo.obtenerUF();
        require(valorUF > 0, "Oraculo sin datos");
        require(block.timestamp - fecha <= ANTIGUEDAD_MAX_UF, "Valor UF desactualizado");

        uint256 montoCLP = (a.montoUF * valorUF) / 10000;
        require(montoCLP > 0, "Monto CLP invalido");

        // Efectos antes de interacciones (patron Checks-Effects-Interactions)
        a.montoCLP = montoCLP;
        a.valorUFDeposito = valorUF;
        a.estado = Estado.Activo;

        token.safeTransferFrom(msg.sender, address(this), montoCLP);

        emit GarantiaDepositada(id, msg.sender, montoCLP, valorUF);
    }

    /// @notice 3a) El arrendador conforme: se devuelve el 100% al arrendatario.
    function aprobarDevolucion(uint256 id)
        external
        nonReentrant
        existe(id)
        soloRol(acuerdos[id].arrendador)
    {
        require(acuerdos[id].estado == Estado.Activo, "El acuerdo no esta activo");
        _liquidar(id, 0);
    }

    /**
     * @notice 3b) Al terminar el arriendo, dentro del plazo de revision, el
     *         arrendador puede reclamar danos (con evidencia hasheada).
     */
    function reportarDano(uint256 id, uint256 montoReclamado, bytes32 hashEvidencia)
        external
        existe(id)
        soloRol(acuerdos[id].arrendador)
    {
        Acuerdo storage a = acuerdos[id];
        require(a.estado == Estado.Activo, "El acuerdo no esta activo");
        require(block.timestamp >= a.fechaTermino, "El arriendo aun no termina");
        require(block.timestamp <= a.fechaTermino + a.plazoRevision, "Plazo de revision vencido");
        require(montoReclamado > 0 && montoReclamado <= a.montoCLP, "Monto reclamado invalido");
        require(hashEvidencia != bytes32(0), "Debe adjuntar evidencia");

        a.montoReclamado = montoReclamado;
        a.hashEvidencia = hashEvidencia;
        a.estado = Estado.EnDisputa;

        emit DanoReportado(id, montoReclamado, hashEvidencia);
    }

    /// @notice 4a) El arrendatario acepta el descuento reclamado.
    function aceptarReclamo(uint256 id)
        external
        nonReentrant
        existe(id)
        soloRol(acuerdos[id].arrendatario)
    {
        Acuerdo storage a = acuerdos[id];
        require(a.estado == Estado.EnDisputa, "No hay disputa");
        emit DisputaResuelta(id, msg.sender, a.montoReclamado);
        _liquidar(id, a.montoReclamado);
    }

    /// @notice 4b) El inspector (arbitro) decide cuanto corresponde al arrendador.
    function resolverDisputa(uint256 id, uint256 paraArrendador)
        external
        nonReentrant
        existe(id)
        soloRol(acuerdos[id].inspector)
    {
        Acuerdo storage a = acuerdos[id];
        require(a.estado == Estado.EnDisputa, "No hay disputa");
        require(paraArrendador <= a.montoReclamado, "No puede superar lo reclamado");
        emit DisputaResuelta(id, msg.sender, paraArrendador);
        _liquidar(id, paraArrendador);
    }

    /**
     * @notice Proteccion al arrendatario: si el arrendador no aprueba ni reclama
     *         dentro del plazo de revision, el arrendatario recupera todo.
     */
    function reclamarDevolucion(uint256 id)
        external
        nonReentrant
        existe(id)
        soloRol(acuerdos[id].arrendatario)
    {
        Acuerdo storage a = acuerdos[id];
        require(a.estado == Estado.Activo, "El acuerdo no esta activo");
        require(block.timestamp > a.fechaTermino + a.plazoRevision, "Aun corre el plazo de revision");
        _liquidar(id, 0);
    }

    /// @notice El arrendador puede cancelar mientras nadie haya depositado.
    function cancelarAcuerdo(uint256 id) external existe(id) soloRol(acuerdos[id].arrendador) {
        require(acuerdos[id].estado == Estado.Creado, "Solo se cancela antes del deposito");
        acuerdos[id].estado = Estado.Cancelado;
        emit AcuerdoCancelado(id);
    }

    // ================================================================ LECTURA

    function obtenerAcuerdo(uint256 id) external view existe(id) returns (Acuerdo memory) {
        return acuerdos[id];
    }

    function idsDe(address participante) external view returns (uint256[] memory) {
        return acuerdosPorParticipante[participante];
    }

    // ================================================================ INTERNO

    function _liquidar(uint256 id, uint256 paraArrendador) private {
        Acuerdo storage a = acuerdos[id];
        uint256 paraArrendatario = a.montoCLP - paraArrendador;

        a.pagadoArrendador = paraArrendador;
        a.devueltoArrendatario = paraArrendatario;
        a.estado = Estado.Finalizado;

        if (paraArrendador > 0) token.safeTransfer(a.arrendador, paraArrendador);
        if (paraArrendatario > 0) token.safeTransfer(a.arrendatario, paraArrendatario);

        emit AcuerdoFinalizado(id, paraArrendador, paraArrendatario);
    }
}
