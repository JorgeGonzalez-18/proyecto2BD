/* =====================================================================
   Parte 5 - Datos sinteticos para probar los saldos sin las Partes 2 a 4
   Simula lo que dejan las Partes 3 y 4 en silver (maestros, TipoCambio,
   Transaccion) y en gold (dimensiones).

   SOLO PARA PRUEBAS. No hace nada si silver.Cuenta ya tiene datos
   (es decir, si el pipeline real ya cargo).

   Contenido:
     - 3 monedas (CRC, USD, EUR), 4 tipos (DEP, RET, TRF, PAG), 3 sucursales
     - 12 cuentas: 6 en CRC, 3 en USD, 2 en EUR y la 100012 (CRC) sin saldo inicial
     - Tipo de cambio diario (dias habiles) de 2025-01-01 a 2026-01-31
     - 480 transacciones de enero 2025 a enero 2026 (aprobadas, pendientes
       y rechazadas) y 4 casos que deben rechazarse:
         9001 cuenta sin saldo inicial          -> SAL_MOV_SIN_SALDO_INICIAL
         9002 transferencia CRC -> cuenta USD   -> SAL_MOV_MONEDA_DISTINTA
         9003 transferencia sin cuenta destino  -> SAL_MOV_TRANSF_INVALIDA
         9004 fecha anterior al saldo inicial   -> SAL_MOV_ANTERIOR_SALDO_INI
   ===================================================================== */
USE BFN_Medallion;
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF EXISTS (SELECT 1 FROM silver.Cuenta)
BEGIN
    PRINT 'silver.Cuenta ya tiene datos: no se cargan datos sinteticos.';
    RETURN;
END;

BEGIN TRAN;

/* ---------- Silver: maestros ---------- */
INSERT INTO silver.Moneda (IdMoneda, CodigoISO, Nombre, EsBase)
VALUES (1, 'CRC', 'Colon costarricense', 1), (2, 'USD', 'Dolar estadounidense', 0), (3, 'EUR', 'Euro', 0);

INSERT INTO silver.TipoTransaccion (IdTipoTransaccion, Codigo, Nombre, RequiereDestino, NaturalezaOrigen, NaturalezaDestino)
VALUES (1, 'DEP', 'Deposito', 0, 'C', NULL),
       (2, 'RET', 'Retiro', 0, 'D', NULL),
       (3, 'TRF', 'Transferencia', 1, 'D', 'C'),
       (4, 'PAG', 'Pago de servicio', 0, 'D', NULL);

INSERT INTO silver.Sucursal (CodigoSucursal, IdSucursal, Nombre, Provincia, Canton, Estado)
VALUES ('SJ-001', 1, 'San Jose Centro', 'San Jose', 'San Jose', 'A'),
       ('AL-001', 2, 'Alajuela Centro', 'Alajuela', 'Alajuela', 'A'),
       ('HE-001', 3, 'Heredia Centro',  'Heredia',  'Heredia',  'A');

INSERT INTO silver.Cliente (IdCliente, Identificacion, Nombre, Apellido, Estado)
VALUES (1, '101110111', 'Ana', 'Mora', 'A'), (2, '202220222', 'Luis', 'Rojas', 'A'),
       (3, '303330333', 'Sofia', 'Vargas', 'A'), (4, '404440444', 'Diego', 'Solis', 'A'),
       (5, '505550555', 'Elena', 'Castro', 'A'), (6, '606660666', 'Mario', 'Jimenez', 'A');

INSERT INTO silver.Cuenta (IdCuenta, NumeroCuenta, IdCliente, CodigoSucursal, IdMoneda, TipoCuenta, FechaApertura, Estado)
VALUES (100001, 'CR-100001', 1, 'SJ-001', 1, 'Ahorro',    '2024-06-01', 'A'),
       (100002, 'CR-100002', 2, 'SJ-001', 1, 'Corriente', '2024-06-01', 'A'),
       (100003, 'CR-100003', 3, 'AL-001', 1, 'Ahorro',    '2024-06-01', 'A'),
       (100004, 'CR-100004', 4, 'AL-001', 1, 'Corriente', '2024-06-01', 'A'),
       (100005, 'CR-100005', 5, 'HE-001', 1, 'Ahorro',    '2024-06-01', 'A'),
       (100006, 'CR-100006', 6, 'HE-001', 1, 'Ahorro',    '2024-06-01', 'A'),
       (100007, 'CR-100007', 1, 'SJ-001', 2, 'Ahorro',    '2024-06-01', 'A'),
       (100008, 'CR-100008', 3, 'AL-001', 2, 'Corriente', '2024-06-01', 'A'),
       (100009, 'CR-100009', 5, 'HE-001', 2, 'Ahorro',    '2024-06-01', 'A'),
       (100010, 'CR-100010', 2, 'SJ-001', 3, 'Ahorro',    '2024-06-01', 'A'),
       (100011, 'CR-100011', 4, 'AL-001', 3, 'Ahorro',    '2024-06-01', 'A'),
       (100012, 'CR-100012', 6, 'HE-001', 1, 'Ahorro',    '2024-06-01', 'A');

INSERT INTO silver.SaldoInicialCuenta (IdSaldoInicial, IdCuenta, FechaSaldoInicial, SaldoInicial, IdMoneda)
SELECT c.IdCuenta - 100000, c.IdCuenta, '2025-01-01',
       CASE c.IdMoneda WHEN 1 THEN 250000 + (c.IdCuenta % 100) * 15000 ELSE 1500 + (c.IdCuenta % 100) * 120 END,
       c.IdMoneda
  FROM silver.Cuenta c
 WHERE c.IdCuenta <> 100012;

/* ---------- Silver: tipo de cambio (dias habiles) ---------- */
WITH d AS (
    SELECT TOP (396) DATEADD(DAY, ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, CAST('2025-01-01' AS date)) AS Fecha
      FROM sys.all_objects
)
INSERT INTO silver.TipoCambio (Fecha, CodigoMoneda, TipoCambioCRC, Fuente, Referencia)
SELECT d.Fecha, m.CodigoMoneda,
       CAST((500 + DATEDIFF(DAY, '2025-01-01', d.Fecha) * 0.12 + (DAY(d.Fecha) % 7) * 0.35) * m.Factor AS decimal(18,4)),
       'Sintetico', CONCAT('TC-', m.CodigoMoneda, '-', CONVERT(char(8), d.Fecha, 112))
  FROM d
 CROSS JOIN (VALUES ('USD', 1.0), ('EUR', 1.08)) m (CodigoMoneda, Factor)
 WHERE d.Fecha <= '2026-01-31'
   AND DATEPART(WEEKDAY, d.Fecha) NOT IN (DATEPART(WEEKDAY, '2025-01-04'), DATEPART(WEEKDAY, '2025-01-05'));

/* ---------- Silver: transacciones ---------- */
WITH n AS (
    SELECT TOP (480) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS n FROM sys.all_objects
),
base AS (
    SELECT n.n,
           100001 + (n.n % 11) AS IdCuentaOrigen,
           CASE n.n % 10 WHEN 4 THEN 2 WHEN 5 THEN 2 WHEN 6 THEN 4 WHEN 7 THEN 3 WHEN 8 THEN 3 ELSE 1 END AS IdTipo,
           DATEADD(DAY, (n.n * 7) % 395, CAST('2025-01-01' AS date)) AS Fecha,
           CASE WHEN n.n % 13 = 0 THEN 'P' WHEN n.n % 17 = 0 THEN 'R' ELSE 'A' END AS Estado
      FROM n
)
INSERT INTO silver.Transaccion (IdTransaccion, IdRegistroOrigen, IdCuentaOrigen, IdCuentaDestino, CodigoSucursal,
       IdTipoTransaccion, IdMoneda, FechaTransaccion, FechaRegistro, Monto, Descripcion, NumeroReferencia, Estado,
       TipoCambioCRC, MontoCRC)
SELECT b.n, b.n, b.IdCuentaOrigen,
       CASE WHEN b.IdTipo = 3 THEN
            CASE WHEN c.IdMoneda = 1 THEN 100001 + ((b.IdCuentaOrigen - 100001 + 1) % 6)
                 WHEN c.IdMoneda = 2 THEN 100007 + ((b.IdCuentaOrigen - 100007 + 1) % 3)
                 ELSE 100010 + ((b.IdCuentaOrigen - 100010 + 1) % 2) END
       END,
       c.CodigoSucursal, b.IdTipo, c.IdMoneda, b.Fecha, b.Fecha,
       m.Monto, CONCAT('Sintetica ', b.n), CONCAT('SIN-', b.n), b.Estado,
       tc.Tasa, ROUND(m.Monto * tc.Tasa, 2)
  FROM base b
  JOIN silver.Cuenta c ON c.IdCuenta = b.IdCuentaOrigen
 CROSS APPLY (SELECT CAST(CASE WHEN c.IdMoneda = 1 THEN 5000 + (b.n * 137) % 90000
                               ELSE 10 + (b.n * 13) % 400 END AS decimal(18,2)) AS Monto) m
 OUTER APPLY (SELECT CAST(1 AS decimal(18,4)) AS Tasa WHERE c.IdMoneda = 1
              UNION ALL
              SELECT x.TipoCambioCRC FROM (SELECT TOP (1) t.TipoCambioCRC FROM silver.TipoCambio t
                                            WHERE t.CodigoMoneda = CASE c.IdMoneda WHEN 2 THEN 'USD' ELSE 'EUR' END
                                              AND t.Fecha <= b.Fecha ORDER BY t.Fecha DESC) x
               WHERE c.IdMoneda <> 1) tc;

/* Casos que deben rechazarse */
INSERT INTO silver.Transaccion (IdTransaccion, IdRegistroOrigen, IdCuentaOrigen, IdCuentaDestino, CodigoSucursal,
       IdTipoTransaccion, IdMoneda, FechaTransaccion, FechaRegistro, Monto, Descripcion, NumeroReferencia, Estado,
       TipoCambioCRC, MontoCRC)
VALUES (9001, 9001, 100012, NULL,   'HE-001', 1, 1, '2025-03-10', '2025-03-10', 15000, 'Cuenta sin saldo inicial', 'SIN-9001', 'A', 1, 15000),
       (9002, 9002, 100001, 100007, 'SJ-001', 3, 1, '2025-04-10', '2025-04-10', 20000, 'Transferencia a cuenta USD', 'SIN-9002', 'A', 1, 20000),
       (9003, 9003, 100002, NULL,   'SJ-001', 3, 1, '2025-05-10', '2025-05-10',  8000, 'Transferencia sin destino', 'SIN-9003', 'A', 1, 8000),
       (9004, 9004, 100003, NULL,   'AL-001', 1, 1, '2024-12-15', '2024-12-15',  5000, 'Antes del saldo inicial', 'SIN-9004', 'A', 1, 5000);

/* ---------- Gold: dimensiones (simulan la Parte 3) ---------- */
WITH d AS (
    SELECT TOP (1096) DATEADD(DAY, ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, CAST('2024-01-01' AS date)) AS Fecha
      FROM sys.all_objects a CROSS JOIN sys.all_objects b
)
INSERT INTO gold.DimFecha (FechaKey, Fecha, Anio, Trimestre, Mes, NombreMes, Periodo, Dia, DiaSemana, NombreDia,
                           EsFinDeSemana, EsFinDeMes)
SELECT CONVERT(int, CONVERT(char(8), Fecha, 112)), Fecha, YEAR(Fecha), DATEPART(QUARTER, Fecha), MONTH(Fecha),
       DATENAME(MONTH, Fecha), YEAR(Fecha) * 100 + MONTH(Fecha), DAY(Fecha),
       (DATEDIFF(DAY, '19000101', Fecha) % 7) + 1, DATENAME(WEEKDAY, Fecha),
       CASE WHEN (DATEDIFF(DAY, '19000101', Fecha) % 7) + 1 IN (6, 7) THEN 1 ELSE 0 END,
       CASE WHEN Fecha = EOMONTH(Fecha) THEN 1 ELSE 0 END
  FROM d
 WHERE Fecha <= '2026-12-31';

INSERT INTO gold.DimMoneda (IdMoneda, CodigoISO, Nombre, EsBase)
SELECT IdMoneda, CodigoISO, Nombre, EsBase FROM silver.Moneda;

INSERT INTO gold.DimSucursal (CodigoSucursal, IdSucursal, Nombre, Provincia, Canton, Estado)
SELECT CodigoSucursal, IdSucursal, Nombre, Provincia, Canton, Estado FROM silver.Sucursal;

INSERT INTO gold.DimTipoTransaccion (IdTipoTransaccion, Codigo, Nombre, RequiereDestino, NaturalezaOrigen, NaturalezaDestino)
SELECT IdTipoTransaccion, Codigo, Nombre, RequiereDestino, NaturalezaOrigen, NaturalezaDestino FROM silver.TipoTransaccion;

INSERT INTO gold.DimCliente (IdCliente, Identificacion, Nombre, Apellido, Estado)
SELECT IdCliente, Identificacion, Nombre, Apellido, Estado FROM silver.Cliente;

INSERT INTO gold.DimCuenta (IdCuenta, NumeroCuenta, ClienteKey, SucursalKey, MonedaKey, TipoCuenta, FechaApertura, Estado)
SELECT c.IdCuenta, c.NumeroCuenta, cl.ClienteKey, s.SucursalKey, m.MonedaKey, c.TipoCuenta, c.FechaApertura, c.Estado
  FROM silver.Cuenta c
  JOIN gold.DimCliente cl ON cl.IdCliente = c.IdCliente
  JOIN gold.DimSucursal s ON s.CodigoSucursal = c.CodigoSucursal
  JOIN gold.DimMoneda m   ON m.IdMoneda = c.IdMoneda;

INSERT INTO gold.DimSaldoCuenta (IdSaldoInicial, CuentaKey, FechaSaldoInicial, SaldoInicial, MonedaKey)
SELECT s.IdSaldoInicial, dc.CuentaKey, s.FechaSaldoInicial, s.SaldoInicial, m.MonedaKey
  FROM silver.SaldoInicialCuenta s
  JOIN gold.DimCuenta dc ON dc.IdCuenta = s.IdCuenta
  JOIN gold.DimMoneda m  ON m.IdMoneda = s.IdMoneda;

COMMIT;

SELECT 'silver.Transaccion' AS Tabla, COUNT(*) AS Filas FROM silver.Transaccion
UNION ALL SELECT 'silver.Transaccion aprobadas', COUNT(*) FROM silver.Transaccion WHERE Estado = 'A'
UNION ALL SELECT 'silver.TipoCambio', COUNT(*) FROM silver.TipoCambio
UNION ALL SELECT 'gold.DimCuenta', COUNT(*) FROM gold.DimCuenta
UNION ALL SELECT 'gold.DimFecha', COUNT(*) FROM gold.DimFecha;
GO
