# Diccionario de datos – BFN_DW

Moneda base del DW: **CRC**. Todas las dimensiones tienen una llave sustituta (`...Key`) y una llave de negocio con restricción `UNIQUE`, que evita duplicados al re-ejecutar el ETL. Cada dimensión (excepto `DimFecha`) incluye el miembro `-1 = "No definido"`.

## Dimensiones

### DimFecha
| Columna | Tipo | Llave | Descripción |
|---|---|---|---|
| FechaKey | int | PK | Fecha en formato yyyymmdd (ej. 20250102) |
| Fecha | date | UQ | Fecha calendario |
| Anio | smallint | | Año |
| Trimestre | tinyint | | Trimestre (1–4) |
| Mes | tinyint | | Mes (1–12) |
| NombreMes | varchar(15) | | Nombre del mes |
| Dia | tinyint | | Día del mes |
| DiaSemana | tinyint | | Número de día de la semana |
| NombreDia | varchar(15) | | Nombre del día |
| EsFinDeMes | bit | | 1 si es el último día del mes (cierre de periodo) |

### DimMoneda
| Columna | Tipo | Llave | Descripción |
|---|---|---|---|
| MonedaKey | int IDENTITY | PK | Llave sustituta |
| IdMoneda | int | UQ | Llave de negocio (BFN_Operacional) |
| CodigoISO | char(3) | | CRC, USD, EUR |
| Nombre | varchar(40) | | Nombre de la moneda |
| EsBase | bit | | 1 para CRC |
| FechaCarga | datetime2 | | Fecha de carga al DW |

### DimSucursal
| Columna | Tipo | Llave | Descripción |
|---|---|---|---|
| SucursalKey | int IDENTITY | PK | Llave sustituta |
| CodigoSucursal | varchar(10) | UQ | Llave de negocio (ej. SJ-001) |
| IdSucursal | int | | Id en el Excel de sucursales |
| Nombre | varchar(150) | | Nombre de la sucursal |
| Provincia | varchar(100) | | Provincia |
| Canton | varchar(100) | | Cantón |
| Estado | char(1) | | Estado de la sucursal |
| FechaCarga | datetime2 | | Fecha de carga al DW |

### DimTipoTransaccion
| Columna | Tipo | Llave | Descripción |
|---|---|---|---|
| TipoTransaccionKey | int IDENTITY | PK | Llave sustituta |
| IdTipoTransaccion | int | UQ | Llave de negocio |
| Codigo | varchar(20) | | Código del tipo |
| Nombre | varchar(50) | | Nombre del tipo |
| RequiereDestino | bit | | 1 si usa cuenta destino (transferencias) |
| NaturalezaOrigen | char(1) | | D = débito, C = crédito sobre la cuenta origen |
| NaturalezaDestino | char(1) | | Naturaleza sobre la cuenta destino |
| FechaCarga | datetime2 | | Fecha de carga al DW |

### DimCliente
| Columna | Tipo | Llave | Descripción |
|---|---|---|---|
| ClienteKey | int IDENTITY | PK | Llave sustituta |
| IdCliente | int | UQ | Llave de negocio |
| Identificacion | varchar(20) | | Cédula / identificación |
| Nombre | varchar(60) | | Nombre |
| Apellido | varchar(60) | | Apellido |
| Correo | varchar(120) | | Correo electrónico |
| Telefono | varchar(20) | | Teléfono |
| FechaNacimiento | date | | Fecha de nacimiento |
| FechaRegistro | datetime2 | | Fecha de registro del cliente |
| Estado | char(1) | | Estado |
| FechaCarga | datetime2 | | Fecha de carga al DW |

### DimCuenta
| Columna | Tipo | Llave | Descripción |
|---|---|---|---|
| CuentaKey | int IDENTITY | PK | Llave sustituta |
| IdCuenta | bigint | UQ | Llave de negocio |
| NumeroCuenta | varchar(24) | | Número de cuenta |
| ClienteKey | int | FK → DimCliente | Titular |
| SucursalKey | int | FK → DimSucursal | Sucursal de la cuenta |
| MonedaKey | int | FK → DimMoneda | Moneda de la cuenta |
| TipoCuenta | varchar(20) | | Tipo de cuenta |
| FechaApertura | date | | Fecha de apertura |
| Estado | char(1) | | Estado |
| FechaCarga | datetime2 | | Fecha de carga al DW |

### DimSaldoCuenta
| Columna | Tipo | Llave | Descripción |
|---|---|---|---|
| SaldoCuentaKey | int IDENTITY | PK | Llave sustituta |
| IdSaldoInicial | bigint | UQ | Llave de negocio |
| CuentaKey | int | FK → DimCuenta | Cuenta |
| FechaSaldoInicial | date | | Fecha del saldo inicial |
| SaldoInicial | decimal(18,2) | | Saldo inicial en moneda de la cuenta |
| MonedaKey | int | FK → DimMoneda | Moneda del saldo |
| FechaCarga | datetime2 | | Fecha de carga al DW |

## Tablas de hechos

### FactTransacciones
Grano: **un movimiento por fila**. Una transferencia genera dos filas (`E` envía, `R` recibe).

| Columna | Tipo | Llave | Descripción |
|---|---|---|---|
| TransaccionKey | bigint IDENTITY | PK | Llave sustituta |
| FechaKey | int | FK → DimFecha | Fecha de la transacción |
| CuentaKey | int | FK → DimCuenta | Cuenta afectada por el movimiento |
| ClienteKey | int | FK → DimCliente | Cliente de la cuenta |
| SucursalKey | int | FK → DimSucursal | Sucursal |
| TipoTransaccionKey | int | FK → DimTipoTransaccion | Tipo |
| MonedaKey | int | FK → DimMoneda | Moneda original |
| IdTransaccion | bigint | UQ (con TipoMovimiento) | Id de negocio |
| IdRegistroOrigen | bigint | | Id del registro en el origen |
| TipoMovimiento | char(1) | UQ (con IdTransaccion) | N normal, E envía, R recibe |
| Naturaleza | char(1) | | D = débito, C = crédito |
| NumeroReferencia | varchar(40) | | Referencia |
| Descripcion | varchar(200) | | Descripción |
| Estado | char(1) | | Estado (A = aprobada) |
| MontoOriginal | decimal(18,2) | | Monto en moneda original (siempre positivo) |
| TipoCambioAplicado | decimal(18,4) | | Tipo de cambio a CRC (1 si ya es CRC) |
| MontoCRC | decimal(18,2) | | Equivalente en CRC |
| FechaCarga | datetime2 | | Fecha de carga |
| IdEjecucion | int | | Ejecución de auditoría que cargó la fila |

### FactSaldosConsolidados
Grano: **una fila por cuenta y por mes**. Solo considera transacciones aprobadas (`Estado = 'A'`).

| Columna | Tipo | Llave | Descripción |
|---|---|---|---|
| SaldoConsolidadoKey | bigint IDENTITY | PK | Llave sustituta |
| CuentaKey | int | FK → DimCuenta, UQ (con FechaKey) | Cuenta |
| FechaKey | int | FK → DimFecha | Último día del periodo |
| MonedaKey | int | FK → DimMoneda | Moneda de la cuenta |
| SaldoCuentaKey | int | FK → DimSaldoCuenta | Saldo inicial de referencia |
| Anio | smallint | | Año del periodo |
| Mes | tinyint | | Mes del periodo |
| SaldoInicial | decimal(18,2) | | Primer periodo: saldo inicial de la cuenta. Siguientes: saldo final del mes anterior |
| TotalCreditos | decimal(18,2) | | Suma de créditos del periodo |
| TotalDebitos | decimal(18,2) | | Suma de débitos del periodo |
| SaldoFinal | decimal(18,2) | | SaldoInicial + TotalCreditos − TotalDebitos |
| TipoCambioCierre | decimal(18,4) | | Tipo de cambio del cierre del periodo |
| SaldoFinalCRC | decimal(18,2) | | SaldoFinal × TipoCambioCierre |
| FechaCarga | datetime2 | | Fecha de carga |
| IdEjecucion | int | | Ejecución de auditoría |

## Tablas de control (BFN_Stage)

| Tabla | Propósito |
|---|---|
| Ctl_AuditoriaETL | Una fila por ejecución de paquete: fechas, extraídos, cargados, rechazados y estado (EnProceso / Exitoso / Error) |
| Ctl_ControlIncremental | Última llave procesada por entidad, para no reprocesar registros |
| Ctl_Errores | Registros rechazados con paquete, tabla de origen, llave y motivo |
