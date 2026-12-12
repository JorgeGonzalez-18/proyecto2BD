/* =====================================================================
   SOLO PARA PRUEBAS: deja BFN_Medallion sin datos para repetir una carga
   inicial completa (Partes 2 a 5). Borra los datos de bronze, silver y gold
   (conserva los miembros -1 de las dimensiones), la auditoria, los errores
   y la bitacora de corridas, y pone todas las watermarks en 0.
   No toca la estructura, los SPs, ctl.ReglaValidacion ni ctl.PasoOrquestacion.
   ===================================================================== */
USE BFN_Medallion;
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

BEGIN TRAN;
    /* Gold: hechos y luego dimensiones (por las FK) */
    DELETE FROM gold.FactSaldosConsolidados;
    DELETE FROM gold.FactTransacciones;
    DELETE FROM gold.DimSaldoCuenta     WHERE SaldoCuentaKey <> -1;
    DELETE FROM gold.DimCuenta          WHERE CuentaKey <> -1;
    DELETE FROM gold.DimCliente         WHERE ClienteKey <> -1;
    DELETE FROM gold.DimSucursal        WHERE SucursalKey <> -1;
    DELETE FROM gold.DimTipoTransaccion WHERE TipoTransaccionKey <> -1;
    DELETE FROM gold.DimMoneda          WHERE MonedaKey <> -1;
    DELETE FROM gold.DimFecha;

    /* Silver y bronze: todas sus tablas */
    DECLARE @sql nvarchar(max) = N'';
    SELECT @sql += N'DELETE FROM ' + QUOTENAME(s.name) + N'.' + QUOTENAME(t.name) + N';' + CHAR(10)
      FROM sys.tables t JOIN sys.schemas s ON s.schema_id = t.schema_id
     WHERE s.name IN ('silver', 'bronze');
    EXEC sys.sp_executesql @sql;

    /* Control */
    DELETE FROM ctl.Errores;
    DELETE FROM ctl.Auditoria;
    DELETE FROM ctl.EjecucionMaestra;
    EXEC ctl.usp_Watermark_Reiniciar;
COMMIT;

PRINT 'BFN_Medallion reiniciada.';
GO
