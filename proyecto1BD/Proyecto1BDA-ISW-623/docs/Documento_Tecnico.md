# Documento técnico – Solución ETL BFN

**Curso:** ISW-623 Bases de Datos Avanzadas · **Proyecto 01**

## 1. Objetivo

Integrar la información bancaria de `BFN_Operacional`, los tipos de cambio (CSV) y las sucursales (Excel) en un Data Warehouse dimensional, mediante dos procesos SSIS independientes y secuenciales, con auditoría, control de errores y carga incremental. La moneda base es el colón costarricense (CRC).

## 2. Arquitectura

| Capa | Componentes |
|---|---|
| Fuentes | `BFN_Operacional` (SQL Server), `02_TipoCambio.csv`, `03_Sucursales.xlsx` |
| Stage | `BFN_Stage`: tablas `Stg_*` y de control `Ctl_*` |
| Data Warehouse | `BFN_DW`: 7 dimensiones, 2 hechos y tablas de trabajo `Wrk_*` |

No hay cargas directas de las fuentes al DW. El detalle está en `docs/Arquitectura_ETL.md`, el modelo en `docs/modelo_dw.md` y las columnas en `docs/diccionario_datos.md`.

### Instalación

1. Restaurar `BFN_Operacional` desde `BFN_Operacional.zip`.
2. Ejecutar en orden: `sql/01_stage/01_BFN_Stage.sql`, `sql/02_control/02_Control.sql`, `sql/03_dw/03_BFN_DW_Dimensiones.sql`, `sql/03_dw/04_BFN_DW_Hechos.sql` y `sql/03_dw/05_BFN_DW_Saldos_Trabajo.sql`. Si las bases ya tenían datos cargados antes de separar las marcas, ejecutar también `06_Migracion_Watermark_DW.sql`.
3. Abrir `ssis/BFN_ETL/BFN_ETL.slnx` y revisar el servidor de las conexiones y la ruta de los archivos fuente.
4. Ejecutar `Master_ETL01_Stage.dtsx` y luego `Master_ETL02_DW.dtsx`.

## 3. Procesos

### 3.1 ETL 01 – Operacional a Stage

| Paquete | Función |
|---|---|
| `ETL01_Maestros` | Recarga monedas, tipos de transacción, clientes y cuentas |
| `ETL01_Archivos` | Recarga tipos de cambio y sucursales |
| `ETL01_Transacciones` | Extrae transacciones y saldos iniciales por watermark |
| `Master_ETL01_Stage` | Orquesta los tres anteriores |

### 3.2 ETL 02 – Stage a Data Warehouse

`Master_ETL02_DW` tiene dos contenedores de secuencia. El segundo solo inicia si el primero termina con éxito, lo que asegura que las dimensiones se carguen antes que los hechos.

| Orden | Contenedor | Paquete |
|---|---|---|
| 1 | Dimensiones | `ETL02_DimFecha_Moneda` |
| 2 | Dimensiones | `ETL02_DimSucursal_TipoTransaccion` |
| 3 | Dimensiones | `ETL02_DimCliente` |
| 4 | Dimensiones | `ETL02_DimCuenta_SaldoCuenta` |
| 5 | Hechos | `ETL02_FactTransacciones` |
| 6 | Hechos | `ETL02_FactSaldosConsolidados` |

## 4. Transformaciones

### 4.1 Dimensiones y transacciones

- Limpieza y homologación de textos, validación de obligatorios, eliminación de duplicados y miembro `-1` para referencias sin coincidencia.
- Cada transferencia genera dos movimientos: `E` (envía, débito) y `R` (recibe, crédito). El resto usa `N`.
- Se conservan el monto original, su moneda, el tipo de cambio aplicado y el equivalente en CRC.

### 4.2 Saldos consolidados

`ETL02_FactSaldosConsolidados` produce una fila por cuenta y mes, en tres flujos de datos.

**DFT 1 – Filtrar Movimientos Aprobados.** Lee solo `Estado = 'A'` y descarta, con su motivo en `Ctl_Errores`:

- cuenta, fecha o tipo de transacción no definidos;
- fecha futura;
- monto menor o igual a cero, o naturaleza no válida;
- moneda distinta a la de la cuenta;
- transferencia incompleta, con la misma cuenta en ambos lados o con otra moneda en la contraparte;
- cuenta sin saldo inicial o movimiento anterior a él.

Si un lado de una transferencia es inválido por contraparte no definida, se descartan ambos, para no afectar una sola cuenta. Un error ya registrado no se vuelve a insertar.

**DFT 2 – Calcular Saldo Inicial y Arrastre.**

- Primer período: saldo inicial de `DimSaldoCuenta`.
- Siguientes: saldo final del mes anterior, calculado con una suma acumulada por cuenta.
- Los meses sin movimientos también se generan, para no romper el arrastre.
- `SaldoFinal = SaldoInicial + TotalCreditos − TotalDebitos`, en la moneda de la cuenta.

**DFT 3 – Convertir a CRC y Cargar Saldos.**

- Tipo de cambio de cierre: el último disponible del mes para la moneda; 1 para CRC.
- `SaldoFinalCRC = ROUND(SaldoFinal × TipoCambioCierre, 2)`.
- Sin tipo de cambio, la fila se rechaza; nunca se asume 1 para una moneda extranjera.
- Un Lookup contra el hecho separa filas nuevas (inserta), modificadas (actualiza) y sin cambios (descarta).

## 5. Auditoría, errores e incremental

- **Auditoría:** `Ctl_AuditoriaETL` guarda paquete, fechas, extraídos, cargados, rechazados, estado y mensaje. En saldos, *extraídos* son movimientos aprobados leídos y *cargados* son saldos insertados más actualizados.
- **Errores:** `Ctl_Errores` guarda la llave y el motivo. El evento `OnError` del paquete de saldos marca la ejecución como `Error`.
- **Incremental:** las transacciones usan `Ctl_ControlIncremental`. ETL 01 y ETL 02 llevan marcas separadas: `Transaccion` y `SaldoInicialCuenta` para la extracción a Stage; `DW_Transaccion` y `DW_SaldoInicialCuenta` para la carga al DW. Así cada proceso avanza y se prueba de forma independiente. Los saldos se recalculan y se comparan con lo cargado, de modo que una transacción atrasada corrige su mes y todos los siguientes.

## 6. Pruebas

Los scripts están en `pruebas/` y las evidencias en `docs/evidencias/`.

| Prueba | FactTransacciones | FactSaldos insertados | FactSaldos actualizados | Filas en FactSaldos |
|---|---|---|---|---|
| Carga inicial | 5997 | 3900 | 0 | 3900 |
| Reejecución sin cambios | +0 | 0 | 0 | 3900 |
| Incremental (3 transacciones) | +4 | 0 | 6 | 3900 |

- **Inicial:** 300 cuentas × 13 meses (enero 2025 a enero 2026) = 3900 saldos. De 5945 movimientos aprobados, 14 fueron rechazados con su motivo.
- **Reejecución:** filas y totales en CRC idénticos; no hubo duplicados.
- **Incremental:** un depósito aprobado, una transferencia aprobada y un depósito pendiente. Se agregaron 4 movimientos y se actualizaron 6 saldos: 3 cuentas en diciembre 2025 y su arrastre a enero 2026. El depósito pendiente no afectó ningún saldo.
- **Verificación:** las 9 reglas de `02_Verificacion.sql` dieron 0 errores, incluidos el arrastre, el tipo de cambio de cierre y un recálculo independiente de los totales.

## 7. Limitaciones conocidas

| Tema | Detalle |
|---|---|
| Extracción por `IdTransaccion` | La transacción con id nulo no se extrae, y el duplicado se descarta sin registrarse. |
| Tipo de cambio en transacciones | Si no existe, `ETL02_FactTransacciones` aplica 1.0 (transacciones 104 y 110). Los saldos excluyen esos movimientos. |
| Cobertura de auditoría | `ETL01_Maestros` y `ETL01_Archivos` no registran auditoría ni rechazos. |
| Conteos de ETL 01 | `ETL01_Transacciones` reporta el total de la tabla Stage, no lo extraído en la ejecución. |
| Conexiones | Los paquetes no comparten servidor (`localhost` y `(localdb)\MSSQLLocalDB`) y las rutas de archivos son fijas. |
