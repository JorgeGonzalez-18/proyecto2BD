/* Carga incremental: 3 transacciones nuevas en el origen.
   5001 deposito aprobado, 5002 transferencia aprobada, 5003 deposito pendiente. */
USE BFN_Operacional;
DECLARE @a bigint, @b bigint, @c bigint;
SELECT @a = MIN(IdCuenta) FROM dbo.Cuenta WHERE IdMoneda = 1 AND Estado = 'A';
SELECT @b = MIN(IdCuenta) FROM dbo.Cuenta WHERE IdMoneda = 1 AND Estado = 'A' AND IdCuenta > @a;
SELECT @c = MIN(IdCuenta) FROM dbo.Cuenta WHERE IdMoneda = 1 AND Estado = 'A' AND IdCuenta > @b;
INSERT INTO dbo.Transaccion (IdTransaccion, IdCuentaOrigen, IdCuentaDestino, CodigoSucursal, IdTipoTransaccion,
       IdMoneda, FechaTransaccion, FechaRegistro, Monto, Descripcion, NumeroReferencia, Estado)
SELECT v.Id, v.Origen, v.Destino, 'SJ-001', v.Tipo, 1, '2025-12-31 10:00:00', '2025-12-31 10:00:00',
       v.Monto, 'Prueba carga incremental', CONCAT('INC-', v.Id), v.Estado
  FROM (VALUES (5001, @a, CAST(NULL AS bigint), 1, 10000.00, 'A'),
               (5002, @b, @c,                   3,  2500.00, 'A'),
               (5003, @a, CAST(NULL AS bigint), 1,  7777.00, 'P')) v (Id, Origen, Destino, Tipo, Monto, Estado)
 WHERE NOT EXISTS (SELECT 1 FROM dbo.Transaccion t WHERE t.IdTransaccion = v.Id);
