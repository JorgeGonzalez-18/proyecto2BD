/* =========================================================================
   Proyecto 02 - Arquitectura Medallion (BFN_Medallion)
   Parte 3 (feature/p3-silver-dims) - Alejandro Gomez
   Archivo: sql/02_silver/silver_maestros_reglas.sql

   Proposito:
     Registrar de forma idempotente el catalogo de reglas de validacion
     de calidad de datos (CodigoRegla) utilizadas por los procedimientos
     Silver de Maestros y Catalogos en ctl.ReglaValidacion.
   ========================================================================= */
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

USE BFN_Medallion;
GO

CREATE OR ALTER PROCEDURE silver.usp_Registrar_Reglas_Maestros
AS
BEGIN
    SET NOCOUNT ON;

    IF OBJECT_ID(N'ctl.ReglaValidacion', N'U') IS NULL
        RETURN;

    MERGE ctl.ReglaValidacion AS t
    USING (
        VALUES
            -- Moneda
            ('MON_ID_INVALIDO',        'SILVER', 'Moneda',             'IdMoneda nulo, no numerico o menor o igual a cero',                                'ERROR'),
            ('MON_ISO_INVALIDO',       'SILVER', 'Moneda',             'CodigoISO nulo o no cumple formato ISO 4217 de 3 letras',                          'ERROR'),
            ('MON_NOMBRE_VACIO',       'SILVER', 'Moneda',             'Nombre de moneda obligatorio nulo o vacio',                                        'ERROR'),
            ('MON_BASE_INCONSISTENTE', 'SILVER', 'Moneda',             'Inconsistencia en indicador EsBase (solo CRC puede ser moneda base)',              'ERROR'),
            ('MON_DUP_ID',             'SILVER', 'Moneda',             'Registro duplicado por IdMoneda en lote Bronze (se conserva el mas reciente)',     'WARNING'),

            -- Sucursal
            ('SUC_ID_INVALIDO',        'SILVER', 'Sucursal',           'IdSucursal no numerico o menor o igual a cero',                                    'ERROR'),
            ('SUC_CODIGO_VACIO',       'SILVER', 'Sucursal',           'CodigoSucursal obligatorio nulo o vacio',                                          'ERROR'),
            ('SUC_NOMBRE_VACIO',       'SILVER', 'Sucursal',           'Nombre de sucursal obligatorio nulo o vacio',                                      'ERROR'),
            ('SUC_ESTADO_INVALIDO',    'SILVER', 'Sucursal',           'Estado de sucursal no homologable a A (Activa) o I (Inactiva)',                    'ERROR'),
            ('SUC_DUP_CODIGO',         'SILVER', 'Sucursal',           'Registro duplicado por CodigoSucursal en Bronze (se conserva el mas reciente)',    'WARNING'),

            -- TipoTransaccion
            ('TTR_ID_INVALIDO',        'SILVER', 'TipoTransaccion',    'IdTipoTransaccion nulo, no numerico o menor o igual a cero',                       'ERROR'),
            ('TTR_CODIGO_VACIO',       'SILVER', 'TipoTransaccion',    'Codigo de tipo de transaccion obligatorio nulo o vacio',                           'ERROR'),
            ('TTR_NOMBRE_VACIO',       'SILVER', 'TipoTransaccion',    'Nombre de tipo de transaccion obligatorio nulo o vacio',                           'ERROR'),
            ('TTR_NAT_ORIGEN_INV',     'SILVER', 'TipoTransaccion',    'NaturalezaOrigen invalida (debe ser D o C)',                                       'ERROR'),
            ('TTR_NAT_DESTINO_INV',    'SILVER', 'TipoTransaccion',    'RequiereDestino=1 exige NaturalezaDestino valida (D o C)',                         'ERROR'),
            ('TTR_DUP_ID',             'SILVER', 'TipoTransaccion',    'Registro duplicado por IdTipoTransaccion en Bronze (se conserva el mas reciente)', 'WARNING'),

            -- TipoCambio
            ('TC_FECHA_INVALIDA',      'SILVER', 'TipoCambio',         'FechaTipoCambio nula o con formato de fecha invalido',                             'ERROR'),
            ('TC_MONEDA_INVALIDA',     'SILVER', 'TipoCambio',         'CodigoMoneda nulo, no cumple 3 letras ISO o es CRC en tabla de divisas',           'ERROR'),
            ('TC_TASA_INVALIDA',       'SILVER', 'TipoCambio',         'TipoCambioCRC nulo, no numerico o menor o igual a cero',                           'ERROR'),
            ('TC_DUP_FECHA_MONEDA',    'SILVER', 'TipoCambio',         'Tipo de cambio duplicado para misma Fecha y Moneda (se conserva el mas reciente)', 'WARNING'),

            -- Cliente
            ('CLI_ID_INVALIDO',        'SILVER', 'Cliente',            'IdCliente nulo o menor o igual a cero',                                            'ERROR'),
            ('CLI_IDENT_VACIA',        'SILVER', 'Cliente',            'Identificacion obligatoria nula o vacia',                                          'ERROR'),
            ('CLI_NOMBRE_VACIO',       'SILVER', 'Cliente',            'Nombre obligatorio del cliente nulo o vacio',                                      'ERROR'),
            ('CLI_APELLIDO_VACIO',     'SILVER', 'Cliente',            'Apellido obligatorio del cliente nulo o vacio',                                    'ERROR'),
            ('CLI_FNAC_INVALIDA',      'SILVER', 'Cliente',            'FechaNacimiento nula o fuera de rango valido (1900 a fecha actual)',               'ERROR'),
            ('CLI_SIN_CONTACTO',       'SILVER', 'Cliente',            'Cliente sin medio de contacto (Correo y Telefono nulos o vacios)',                 'ERROR'),
            ('CLI_CORREO_INVALIDO',    'SILVER', 'Cliente',            'Formato de correo electronico invalido',                                           'ERROR'),
            ('CLI_ESTADO_INVALIDO',    'SILVER', 'Cliente',            'Estado de cliente invalido (debe ser A o I)',                                      'ERROR'),
            ('CLI_DUP_ID',             'SILVER', 'Cliente',            'Registro duplicado por IdCliente en lote Bronze (se conserva el mas reciente)',    'WARNING'),

            -- Cuenta
            ('CTA_ID_INVALIDO',        'SILVER', 'Cuenta',             'IdCuenta nulo o menor o igual a cero',                                             'ERROR'),
            ('CTA_NUMERO_VACIO',       'SILVER', 'Cuenta',             'NumeroCuenta obligatorio nulo o vacio',                                            'ERROR'),
            ('CTA_CLIENTE_INVALIDO',   'SILVER', 'Cuenta',             'IdCliente nulo o menor o igual a cero en cuenta',                                  'ERROR'),
            ('CTA_SUCURSAL_VACIA',     'SILVER', 'Cuenta',             'CodigoSucursal obligatorio nulo o vacio en cuenta',                                'ERROR'),
            ('CTA_MONEDA_INVALIDA',    'SILVER', 'Cuenta',             'IdMoneda nulo o menor o igual a cero en cuenta',                                   'ERROR'),
            ('CTA_FAPERTURA_NULA',     'SILVER', 'Cuenta',             'FechaApertura nula o invalida',                                                    'ERROR'),
            ('CTA_ESTADO_INVALIDO',    'SILVER', 'Cuenta',             'Estado de cuenta invalido (debe ser A, I o C)',                                    'ERROR'),
            ('CTA_DUP_ID',             'SILVER', 'Cuenta',             'Registro duplicado por IdCuenta en lote Bronze (se conserva el mas reciente)',     'WARNING'),

            -- SaldoInicialCuenta
            ('SAL_ID_INVALIDO',        'SILVER', 'SaldoInicialCuenta', 'IdSaldoInicial nulo o menor o igual a cero',                                       'ERROR'),
            ('SAL_CUENTA_INVALIDA',    'SILVER', 'SaldoInicialCuenta', 'IdCuenta nulo o menor o igual a cero en saldo inicial',                            'ERROR'),
            ('SAL_FECHA_NULA',         'SILVER', 'SaldoInicialCuenta', 'FechaSaldoInicial nula o invalida',                                                'ERROR'),
            ('SAL_MONTO_NEGATIVO',     'SILVER', 'SaldoInicialCuenta', 'SaldoInicial nulo o negativo',                                                     'ERROR'),
            ('SAL_MONEDA_INVALIDA',    'SILVER', 'SaldoInicialCuenta', 'IdMoneda nulo o menor o igual a cero en saldo inicial',                            'ERROR'),
            ('SAL_DUP_ID',             'SILVER', 'SaldoInicialCuenta', 'Registro duplicado por IdSaldoInicial en lote Bronze (se conserva el mas reciente)','WARNING')
    ) AS s (CodigoRegla, Capa, Entidad, Descripcion, Severidad)
    ON t.CodigoRegla = s.CodigoRegla
    WHEN MATCHED AND (
           t.Capa        <> s.Capa
        OR t.Entidad     <> s.Entidad
        OR t.Descripcion <> s.Descripcion
        OR t.Severidad   <> s.Severidad
    ) THEN
        UPDATE SET
            t.Capa        = s.Capa,
            t.Entidad     = s.Entidad,
            t.Descripcion = s.Descripcion,
            t.Severidad   = s.Severidad
    WHEN NOT MATCHED BY TARGET THEN
        INSERT (CodigoRegla, Capa, Entidad, Descripcion, Severidad)
        VALUES (s.CodigoRegla, s.Capa, s.Entidad, s.Descripcion, s.Severidad);
END;
GO
