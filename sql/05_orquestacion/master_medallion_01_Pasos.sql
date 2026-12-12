/* =====================================================================
   Parte 5 - Orquestacion: catalogo de pasos
   ctl.PasoOrquestacion define que SPs ejecuta ctl.usp_Master_Medallion y en
   que orden. Cada parte puede ajustar el nombre de sus SPs aqui sin tocar el
   orquestador. Todos los SPs reciben solo @IdEjecucionMaestra.

   Orden (ver docs/arquitectura_medallion.md):
     100 Bronze  -> 200 Silver maestros -> 300 Gold dimensiones
     -> 400 Silver transacciones -> 500 Gold FactTransacciones
     -> 600 Silver saldos -> 700 Gold FactSaldosConsolidados

   Bronze usa los SPs de la Parte 2. Los de archivos toman la ruta de
   ctl.Parametro (RutaTipoCambio, RutaSucursales); configurarla antes de correr:
     EXEC ctl.usp_Parametro_Establecer 'RutaTipoCambio', N'C:\ruta\02_TipoCambio.csv';
     EXEC ctl.usp_Parametro_Establecer 'RutaSucursales', N'C:\ruta\03_Sucursales.xlsx';
   ===================================================================== */
USE BFN_Medallion;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

IF OBJECT_ID('ctl.PasoOrquestacion') IS NULL
CREATE TABLE ctl.PasoOrquestacion (
    Orden          int           NOT NULL CONSTRAINT PK_PasoOrquestacion PRIMARY KEY,
    Fase           varchar(40)   NOT NULL,
    Capa           varchar(10)   NOT NULL,
    Procedimiento  sysname       NOT NULL CONSTRAINT UQ_PasoOrquestacion_Proc UNIQUE,
    Parte          tinyint       NOT NULL,
    Activo         bit           NOT NULL CONSTRAINT DF_PasoOrquestacion_Activo DEFAULT (1),
    Descripcion    nvarchar(200) NULL,
    CONSTRAINT CK_PasoOrquestacion_Capa CHECK (Capa IN ('bronze','silver','gold'))
);
GO

/* Bases instaladas con los nombres Bronze propuestos antes de la Parte 2:
   se quitan para cargar los SPs reales de Douglas (bronze.usp_Cargar_*). */
DELETE FROM ctl.PasoOrquestacion
 WHERE Capa = 'bronze'
   AND Procedimiento IN ('bronze.usp_Cargar_Moneda', 'bronze.usp_Cargar_TipoTransaccion', 'bronze.usp_Cargar_Cliente',
                         'bronze.usp_Cargar_Cuenta', 'bronze.usp_Cargar_SaldoInicialCuenta', 'bronze.usp_Cargar_Sucursal');
GO

INSERT INTO ctl.PasoOrquestacion (Orden, Fase, Capa, Procedimiento, Parte, Descripcion)
SELECT v.Orden, v.Fase, v.Capa, v.Procedimiento, v.Parte, v.Descripcion
FROM (VALUES
    -- Bronze (Parte 2)
    (110, 'Bronze',               'bronze', 'bronze.usp_Cargar_Maestros',           2, N'Snapshot de Moneda, TipoTransaccion, Cliente y Cuenta'),
    (150, 'Bronze',               'bronze', 'bronze.usp_Cargar_SaldoInicial',       2, N'Incremental por IdSaldoInicial'),
    (160, 'Bronze',               'bronze', 'bronze.usp_Cargar_Transaccion',        2, N'Incremental por IdRegistroOrigen'),
    (170, 'Bronze',               'bronze', 'bronze.usp_Cargar_TipoCambio',         2, N'02_TipoCambio.csv (ruta en ctl.Parametro)'),
    (180, 'Bronze',               'bronze', 'bronze.usp_Cargar_Sucursales',         2, N'03_Sucursales (ruta en ctl.Parametro)'),
    -- Silver maestros y catalogos (Parte 3)
    (210, 'Silver maestros',      'silver', 'silver.usp_Cargar_Moneda',             3, NULL),
    (220, 'Silver maestros',      'silver', 'silver.usp_Cargar_TipoTransaccion',    3, NULL),
    (230, 'Silver maestros',      'silver', 'silver.usp_Cargar_Sucursal',           3, NULL),
    (240, 'Silver maestros',      'silver', 'silver.usp_Cargar_Cliente',            3, NULL),
    (250, 'Silver maestros',      'silver', 'silver.usp_Cargar_Cuenta',             3, NULL),
    (260, 'Silver maestros',      'silver', 'silver.usp_Cargar_SaldoInicialCuenta', 3, NULL),
    (270, 'Silver maestros',      'silver', 'silver.usp_Cargar_TipoCambio',         3, NULL),
    -- Gold dimensiones (Parte 3)
    (310, 'Gold dimensiones',     'gold',   'gold.usp_Cargar_DimFecha',             3, NULL),
    (320, 'Gold dimensiones',     'gold',   'gold.usp_Cargar_DimMoneda',            3, NULL),
    (330, 'Gold dimensiones',     'gold',   'gold.usp_Cargar_DimSucursal',          3, NULL),
    (340, 'Gold dimensiones',     'gold',   'gold.usp_Cargar_DimTipoTransaccion',   3, NULL),
    (350, 'Gold dimensiones',     'gold',   'gold.usp_Cargar_DimCliente',           3, NULL),
    (360, 'Gold dimensiones',     'gold',   'gold.usp_Cargar_DimCuenta',            3, NULL),
    (370, 'Gold dimensiones',     'gold',   'gold.usp_Cargar_DimSaldoCuenta',       3, NULL),
    -- Transacciones (Parte 4)
    (410, 'Silver transacciones', 'silver', 'silver.usp_Cargar_Transaccion',        4, NULL),
    (510, 'Gold transacciones',   'gold',   'gold.usp_Cargar_FactTransacciones',    4, NULL),
    -- Saldos (Parte 5)
    (610, 'Silver saldos',        'silver', 'silver.usp_Cargar_SaldoMovimiento',    5, N'Movimientos aprobados desdoblados por cuenta'),
    (620, 'Silver saldos',        'silver', 'silver.usp_Cargar_SaldoCuentaMensual', 5, N'Consolidado mensual con arrastre y TC de cierre'),
    (710, 'Gold saldos',          'gold',   'gold.usp_Cargar_FactSaldosConsolidados', 5, N'Hecho de saldos por cuenta y mes')
) AS v (Orden, Fase, Capa, Procedimiento, Parte, Descripcion)
WHERE NOT EXISTS (SELECT 1 FROM ctl.PasoOrquestacion p WHERE p.Orden = v.Orden);
GO
