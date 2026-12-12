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
            ('MON_ID_INVALIDO',        'silver', 'Moneda',             'IdMoneda nulo, no numerico o menor o igual a cero',                                'ERROR'),
            ('MON_ISO_INVALIDO',       'silver', 'Moneda',             'CodigoISO nulo o no cumple formato ISO 4217 de 3 letras',                          'ERROR'),
            ('MON_NOMBRE_VACIO',       'silver', 'Moneda',             'Nombre de moneda obligatorio nulo o vacio',                                        'ERROR'),
            ('MON_BASE_INCONSISTENTE', 'silver', 'Moneda',             'Inconsistencia en indicador EsBase (solo CRC puede ser moneda base)',              'ERROR'),
            ('MON_DUP_ID',             'silver', 'Moneda',             'Registro duplicado por IdMoneda en lote Bronze (se conserva el mas reciente)',     'WARNING'),

            -- Sucursal
            ('SUC_ID_INVALIDO',        'silver', 'Sucursal',           'IdSucursal no numerico o menor o igual a cero',                                    'ERROR'),
            ('SUC_CODIGO_VACIO',       'silver', 'Sucursal',           'CodigoSucursal obligatorio nulo o vacio',                                          'ERROR'),
            ('SUC_NOMBRE_VACIO',       'silver', 'Sucursal',           'Nombre de sucursal obligatorio nulo o vacio',                                      'ERROR'),
            ('SUC_ESTADO_INVALIDO',    'silver', 'Sucursal',           'Estado de sucursal no homologable a A (Activa) o I (Inactiva)',                    'ERROR'),
            ('SUC_DUP_CODIGO',         'silver', 'Sucursal',           'Registro duplicado por CodigoSucursal en Bronze (se conserva el mas reciente)',    'WARNING'),

            -- TipoTransaccion
            ('TTR_ID_INVALIDO',        'silver', 'TipoTransaccion',    'IdTipoTransaccion nulo, no numerico o menor o igual a cero',                       'ERROR'),
            ('TTR_CODIGO_VACIO',       'silver', 'TipoTransaccion',    'Codigo de tipo de transaccion obligatorio nulo o vacio',                           'ERROR'),
            ('TTR_NOMBRE_VACIO',       'silver', 'TipoTransaccion',    'Nombre de tipo de transaccion obligatorio nulo o vacio',                           'ERROR'),
            ('TTR_NAT_ORIGEN_INV',     'silver', 'TipoTransaccion',    'NaturalezaOrigen invalida (debe ser D o C)',                                       'ERROR'),
            ('TTR_NAT_DESTINO_INV',    'silver', 'TipoTransaccion',    'RequiereDestino=1 exige NaturalezaDestino valida (D o C)',                         'ERROR'),
            ('TTR_DUP_ID',             'silver', 'TipoTransaccion',    'Registro duplicado por IdTipoTransaccion en Bronze (se conserva el mas reciente)', 'WARNING'),

            -- TipoCambio
            ('TC_FECHA_INVALIDA',      'silver', 'TipoCambio',         'FechaTipoCambio nula o con formato de fecha invalido',                             'ERROR'),
            ('TC_MONEDA_INVALIDA',     'silver', 'TipoCambio',         'CodigoMoneda nulo, no cumple 3 letras ISO o es CRC en tabla de divisas',           'ERROR'),
            ('TC_TASA_INVALIDA',       'silver', 'TipoCambio',         'TipoCambioCRC nulo, no numerico o menor o igual a cero',                           'ERROR'),
            ('TC_DUP_FECHA_MONEDA',    'silver', 'TipoCambio',         'Tipo de cambio duplicado para misma Fecha y Moneda (se conserva el mas reciente)', 'WARNING'),

            -- Cliente
            ('CLI_ID_INVALIDO',        'silver', 'Cliente',            'IdCliente nulo o menor o igual a cero',                                            'ERROR'),
            ('CLI_IDENT_VACIA',        'silver', 'Cliente',            'Identificacion obligatoria nula o vacia',                                          'ERROR'),
            ('CLI_NOMBRE_VACIO',       'silver', 'Cliente',            'Nombre obligatorio del cliente nulo o vacio',                                      'ERROR'),
            ('CLI_APELLIDO_VACIO',     'silver', 'Cliente',            'Apellido obligatorio del cliente nulo o vacio',                                    'ERROR'),
            ('CLI_FNAC_INVALIDA',      'silver', 'Cliente',            'FechaNacimiento nula o fuera de rango valido (1900 a fecha actual)',               'ERROR'),
            ('CLI_SIN_CONTACTO',       'silver', 'Cliente',            'Cliente sin medio de contacto (Correo y Telefono nulos o vacios)',                 'ERROR'),
            ('CLI_CORREO_INVALIDO',    'silver', 'Cliente',            'Formato de correo electronico invalido',                                           'ERROR'),
            ('CLI_ESTADO_INVALIDO',    'silver', 'Cliente',            'Estado de cliente invalido (debe ser A o I)',                                      'ERROR'),
            ('CLI_DUP_ID',             'silver', 'Cliente',            'Registro duplicado por IdCliente en lote Bronze (se conserva el mas reciente)',    'WARNING'),

            -- Cuenta
            ('CTA_ID_INVALIDO',        'silver', 'Cuenta',             'IdCuenta nulo o menor o igual a cero',                                             'ERROR'),
            ('CTA_NUMERO_VACIO',       'silver', 'Cuenta',             'NumeroCuenta obligatorio nulo o vacio',                                            'ERROR'),
            ('CTA_CLIENTE_INVALIDO',   'silver', 'Cuenta',             'IdCliente nulo o menor o igual a cero en cuenta',                                  'ERROR'),
            ('CTA_SUCURSAL_VACIA',     'silver', 'Cuenta',             'CodigoSucursal obligatorio nulo o vacio en cuenta',                                'ERROR'),
            ('CTA_MONEDA_INVALIDA',    'silver', 'Cuenta',             'IdMoneda nulo o menor o igual a cero en cuenta',                                   'ERROR'),
            ('CTA_FAPERTURA_NULA',     'silver', 'Cuenta',             'FechaApertura nula o invalida',                                                    'ERROR'),
            ('CTA_ESTADO_INVALIDO',    'silver', 'Cuenta',             'Estado de cuenta invalido (debe ser A, I o C)',                                    'ERROR'),
            ('CTA_DUP_ID',             'silver', 'Cuenta',             'Registro duplicado por IdCuenta en lote Bronze (se conserva el mas reciente)',     'WARNING'),

            -- SaldoInicialCuenta
            ('SAL_ID_INVALIDO',        'silver', 'SaldoInicialCuenta', 'IdSaldoInicial nulo o menor o igual a cero',                                       'ERROR'),
            ('SAL_CUENTA_INVALIDA',    'silver', 'SaldoInicialCuenta', 'IdCuenta nulo o menor o igual a cero en saldo inicial',                            'ERROR'),
            ('SAL_FECHA_NULA',         'silver', 'SaldoInicialCuenta', 'FechaSaldoInicial nula o invalida',                                                'ERROR'),
            ('SAL_MONTO_NEGATIVO',     'silver', 'SaldoInicialCuenta', 'SaldoInicial nulo o negativo',                                                     'ERROR'),
            ('SAL_MONEDA_INVALIDA',    'silver', 'SaldoInicialCuenta', 'IdMoneda nulo o menor o igual a cero en saldo inicial',                            'ERROR'),
            ('SAL_DUP_ID',             'silver', 'SaldoInicialCuenta', 'Registro duplicado por IdSaldoInicial en lote Bronze (se conserva el mas reciente)','WARNING')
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
