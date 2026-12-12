/* Solo para bases ya cargadas antes de separar las marcas de ETL 01 y ETL 02.
   Inicializa las marcas de ETL 02 con lo que ya existe en BFN_DW, para no reprocesarlo.
   En una instalacion nueva no tiene efecto. */
USE BFN_Stage;
GO
DECLARE @t bigint, @s bigint;
SELECT @t = ISNULL(MAX(IdTransaccion), 0) FROM BFN_DW.dbo.FactTransacciones;
SELECT @s = ISNULL(MAX(IdSaldoInicial), 0) FROM BFN_DW.dbo.DimSaldoCuenta;
EXEC dbo.usp_Incremental_Actualizar @Entidad = 'DW_Transaccion', @UltimoIdProcesado = @t;
EXEC dbo.usp_Incremental_Actualizar @Entidad = 'DW_SaldoInicialCuenta', @UltimoIdProcesado = @s;
GO
