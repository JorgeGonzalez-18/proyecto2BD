/* =====================================================================
   Verifica que la estructura de la Parte 1 quedo creada.
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO
SET NOCOUNT ON;

SELECT s.name AS Esquema,
       SUM(CASE WHEN o.type = 'U'  THEN 1 ELSE 0 END) AS Tablas,
       SUM(CASE WHEN o.type = 'P'  THEN 1 ELSE 0 END) AS Procedimientos,
       SUM(CASE WHEN o.type = 'V'  THEN 1 ELSE 0 END) AS Vistas
FROM sys.schemas s
LEFT JOIN sys.objects o ON o.schema_id = s.schema_id
WHERE s.name IN ('bronze','silver','gold','ctl')
GROUP BY s.name
ORDER BY CASE s.name WHEN 'bronze' THEN 1 WHEN 'silver' THEN 2 WHEN 'gold' THEN 3 ELSE 4 END;

-- Objetos esperados que falten (debe devolver 0 filas)
SELECT v.Objeto AS ObjetoFaltante
FROM (VALUES
  ('bronze.Cliente'),('bronze.Cuenta'),('bronze.Moneda'),('bronze.TipoTransaccion'),
  ('bronze.SaldoInicialCuenta'),('bronze.Transaccion'),('bronze.TipoCambio'),('bronze.Sucursal'),
  ('silver.Cliente'),('silver.Cuenta'),('silver.Moneda'),('silver.TipoTransaccion'),
  ('silver.SaldoInicialCuenta'),('silver.Transaccion'),('silver.TipoCambio'),('silver.Sucursal'),
  ('silver.SaldoMovimiento'),('silver.SaldoCuentaMensual'),
  ('gold.DimFecha'),('gold.DimMoneda'),('gold.DimSucursal'),('gold.DimTipoTransaccion'),
  ('gold.DimCliente'),('gold.DimCuenta'),('gold.DimSaldoCuenta'),
  ('gold.FactTransacciones'),('gold.FactSaldosConsolidados'),
  ('ctl.EjecucionMaestra'),('ctl.Auditoria'),('ctl.Watermark'),('ctl.Errores'),('ctl.ReglaValidacion'),('ctl.Parametro'),('ctl.usp_Parametro_Establecer'),
  ('ctl.usp_EjecucionMaestra_Inicio'),('ctl.usp_EjecucionMaestra_Fin'),
  ('ctl.usp_Auditoria_Inicio'),('ctl.usp_Auditoria_Fin'),('ctl.usp_Auditoria_Error'),
  ('ctl.usp_Error_Registrar'),('ctl.usp_Watermark_Obtener'),('ctl.usp_Watermark_Actualizar'),
  ('ctl.usp_Watermark_Reiniciar')
) AS v (Objeto)
WHERE OBJECT_ID(v.Objeto) IS NULL;

SELECT Capa, Entidad, UltimoId, UltimaFecha FROM ctl.Watermark ORDER BY Capa, Entidad;
GO
