/* =====================================================================
   Proyecto 02 - BFN Arquitectura Medallion
   Parte 2 (Douglas Ordonez) - 06_Bronze_Pruebas.sql
   Script de pruebas para la capa Bronze:
     1. Ejecuta bronze.usp_Master_Bronze (1ra corrida)
     2. Re-ejecuta bronze.usp_Master_Bronze (2da corrida: verifica idempotencia)
     3. Muestra conteos, watermarks y resumen de auditoria
   Nota: Ajustar las rutas @RutaTipoCambio y @RutaSucursales segun cada PC.
   Si usa .xlsx con OPENROWSET, requiere tener habilitado:
     EXEC sp_configure 'show advanced options', 1; RECONFIGURE;
     EXEC sp_configure 'Ad Hoc Distributed Queries', 1; RECONFIGURE;
   ===================================================================== */
USE BFN_Medallion;
GO

DECLARE @RutaTC  nvarchar(500) = N'C:\Users\dougl\Downloads\proyecto2BD-main\proyecto2BD\proyecto1BD\Proyecto1BDA-ISW-623\fuentes\02_TipoCambio.csv';
DECLARE @RutaSuc nvarchar(500) = N'C:\Users\dougl\Downloads\proyecto2BD-main\proyecto2BD\proyecto1BD\Proyecto1BDA-ISW-623\fuentes\03_Sucursales.xlsx';
DECLARE @IdMaestra int;

-- 1. Primera corrida (carga completa / incremental segun watermark actual)
EXEC ctl.usp_EjecucionMaestra_Inicio
    @TipoCarga          = 'Incremental',
    @IdEjecucionMaestra = @IdMaestra OUTPUT;

EXEC bronze.usp_Master_Bronze
    @RutaTipoCambio     = @RutaTC,
    @RutaSucursales     = @RutaSuc,
    @IdEjecucionMaestra = @IdMaestra;

EXEC ctl.usp_EjecucionMaestra_Fin
    @IdEjecucionMaestra = @IdMaestra,
    @Estado             = 'Exitoso',
    @Mensaje            = N'Corrida 1 de prueba Bronze completada.';

-- 2. Segunda corrida inmediata (SaldoInicialCuenta y Transaccion deben insertar 0)
EXEC ctl.usp_EjecucionMaestra_Inicio
    @TipoCarga          = 'Incremental',
    @IdEjecucionMaestra = @IdMaestra OUTPUT;

EXEC bronze.usp_Master_Bronze
    @RutaTipoCambio     = @RutaTC,
    @RutaSucursales     = @RutaSuc,
    @IdEjecucionMaestra = @IdMaestra;

EXEC ctl.usp_EjecucionMaestra_Fin
    @IdEjecucionMaestra = @IdMaestra,
    @Estado             = 'Exitoso',
    @Mensaje            = N'Corrida 2 de prueba Bronze (idempotencia) completada.';
GO

-- 3. Verificacion de conteos en Bronze
SELECT 'bronze.Moneda'             AS Tabla, COUNT(*) AS Filas FROM bronze.Moneda
UNION ALL SELECT 'bronze.TipoTransaccion',   COUNT(*) FROM bronze.TipoTransaccion
UNION ALL SELECT 'bronze.Cliente',           COUNT(*) FROM bronze.Cliente
UNION ALL SELECT 'bronze.Cuenta',            COUNT(*) FROM bronze.Cuenta
UNION ALL SELECT 'bronze.TipoCambio',        COUNT(*) FROM bronze.TipoCambio
UNION ALL SELECT 'bronze.Sucursal',          COUNT(*) FROM bronze.Sucursal
UNION ALL SELECT 'bronze.SaldoInicialCuenta',COUNT(*) FROM bronze.SaldoInicialCuenta
UNION ALL SELECT 'bronze.Transaccion',       COUNT(*) FROM bronze.Transaccion;

-- 4. Verificacion de Watermarks de Bronze
SELECT * FROM ctl.Watermark WHERE Capa = 'bronze';

-- 5. Resumen de auditoria de las ultimas ejecuciones
SELECT TOP 20 *
FROM ctl.vw_ResumenEjecuciones
WHERE Capa = 'bronze'
ORDER BY IdEjecucion DESC;
GO