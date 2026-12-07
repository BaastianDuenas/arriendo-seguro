# ArriendoSeguro: garantía de arriendo descentralizada

DApp que custodia el mes de garantía de un arriendo en un smart contract tipo escrow, en la red de prueba **Ethereum Sepolia**.
Proyecto EFT de Fundamentos de Blockchain (BCY0010), Duoc UC.

## Estructura

```
contracts/
  CLPToken.sol          ERC-20 "Peso Chileno Token" (stablecoin simulada, 1 CLPT = 1 CLP, 0 decimales)
  OraculoUF.sol         Oráculo que publica el valor de la UF en la cadena
  GarantiaArriendo.sol  Contrato principal (escrow) con estados, roles y firma digital
index.html              Frontend de la DApp (HTML + JS + ethers.js v6 + MetaMask)
```

## Flujo del acuerdo

```
Arrendador: crearAcuerdo() ──► [Creado] ──(cancelarAcuerdo)──► [Cancelado]
                                  │
Arrendatario: approve() + firma ECDSA + firmarYDepositar()
                                  ▼
                              [Activo]  (CLPT custodiados por el contrato)
             ┌────────────────────┼─────────────────────────────┐
 aprobarDevolucion()     reportarDano() (tras el término,      reclamarDevolucion()
 (100% al arrendatario)   dentro del plazo de revisión)        (si el arrendador no respondió)
             │                    ▼                              │
             │              [EnDisputa]                          │
             │     aceptarReclamo()  /  resolverDisputa()        │
             │        (arrendatario)      (inspector)            │
             └────────────────────┴──────────────►  [Finalizado] ◄┘
```

## 1. Preparar MetaMask

1. Instala MetaMask y crea **3 cuentas**: Arrendador, Arrendatario e Inspector.
2. Activa "Mostrar redes de prueba" y selecciona **Sepolia**.
3. Consigue ETH de prueba para las 3 cuentas en un faucet de Sepolia (por ejemplo, Google Cloud Web3 Faucet o el de Alchemy). Con 0,05 ETH por cuenta alcanza.

## 2. Desplegar los contratos en Remix (https://remix.ethereum.org)

1. Crea los 3 archivos `.sol` en Remix y pega el código. Remix descarga solo los `import "@openzeppelin/..."`.
2. Pestaña **Solidity Compiler**: versión 0.8.20 o superior. Compila los 3.
3. Pestaña **Deploy & Run**: Environment = **Injected Provider – MetaMask** (cuenta Arrendador o una cuenta "admin").
4. Despliega en este orden:
   1. `CLPToken` (sin parámetros). Copia su dirección.
   2. `OraculoUF(valorInicial)`, con la UF del día × 100. Ejemplo: si la UF vale $39.500,12, pones `3950012`.
   3. `GarantiaArriendo(token_, oraculo_)`, con las dos direcciones anteriores.
5. Anota la dirección de `GarantiaArriendo` y el **número de bloque** del despliegue (lo ves en Etherscan).
6. (Recomendado) Verifica los contratos en Etherscan para mostrar el código público en la defensa.

## 3. Publicar el frontend

- **Opción A, GitHub Pages:** sube el repo, ve a Settings → Pages → rama `main`, carpeta `/root`. El enlace queda como `https://usuario.github.io/arriendo-seguro/`.
- **Opción B, Vercel:** "Add New Project", importa el repo y despliega sin configuración extra.

Luego abre la página, despliega «Configuración» y pega la dirección de `GarantiaArriendo` y el bloque de despliegue.
También puedes dejarlos fijos en la constante `CONFIG` de `index.html`.

> La página tiene que abrirse desde `https://` o `localhost`, no con doble clic en el archivo, para que MetaMask se conecte.
> Para probar en local: `npx serve .` o `python3 -m http.server`.

## 4. Guion de demo (5 min)

| Paso | Cuenta | Acción en la DApp |
|------|--------|-------------------|
| 1 | Las 3 | Conectar MetaMask y usar «Obtener 2.000.000 CLPT» en la cuenta Arrendatario |
| 2 | Admin del oráculo | «Traer UF del día» y luego «Publicar en blockchain» |
| 3 | Arrendador | Crear acuerdo: 15 UF, término en **3 minutos**, plazo de revisión de **5 minutos**, adjuntar PDF |
| 4 | Arrendatario | «Firmar términos y depositar garantía»: aparecen 3 ventanas de MetaMask (approve, firma, depósito) |
| 5 | Cualquiera | Verificador público: subir el PDF original (✔) y luego uno modificado (✘) |
| 6 | Arrendador | Cuando pase el término, «Reportar daño» por 100.000 CLPT con una foto como evidencia |
| 7 | Inspector | «Resolver disputa» asignando, por ejemplo, 60.000 CLPT al arrendador |
| 8 | Cualquiera | Auditoría: «Cargar eventos» y abrir las tx en Etherscan (bloque, hash, gas, firma) |

Escenarios alternativos: el arrendador aprueba la devolución total, el arrendatario acepta el reclamo, o el arrendatario recupera todo con `reclamarDevolucion` cuando vence el plazo sin respuesta.

## Seguridad aplicada

- **Checks-Effects-Interactions** y `ReentrancyGuard` en todas las funciones que mueven fondos.
- `SafeERC20` para transferencias.
- Control de acceso por rol (`soloRol`).
- La firma ECDSA (EIP-191) incluye la dirección del contrato y el `chainId`, así no se puede reutilizar (anti-replay). Se verifica con `ECDSA.recover` de OpenZeppelin, que además rechaza firmas maleables.
- Oráculo con fuentes autorizadas, límite de variación del 5% (*circuit breaker*) y rechazo de datos con más de 7 días.
- Privacidad: en la cadena solo quedan direcciones y hashes SHA-256. Nunca nombres, RUT ni documentos.

## Limitaciones conocidas (para el informe)

- El oráculo es centralizado (una cuenta). En producción iría Chainlink Functions con varias fuentes.
- El inspector es un punto de confianza. Se mejoraría con multisig 2 de 3 o un panel de árbitros elegido por DAO.
- CLPT es un token de prueba. En producción haría falta una stablecoin regulada con respaldo 1:1.
