# Modelo dimensional – BFN_DW

```mermaid
erDiagram
    DimFecha ||--o{ FactTransacciones : "FechaKey"
    DimFecha ||--o{ FactSaldosConsolidados : "FechaKey"
    DimCuenta ||--o{ FactTransacciones : "CuentaKey"
    DimCuenta ||--o{ FactSaldosConsolidados : "CuentaKey"
    DimCliente ||--o{ FactTransacciones : "ClienteKey"
    DimSucursal ||--o{ FactTransacciones : "SucursalKey"
    DimTipoTransaccion ||--o{ FactTransacciones : "TipoTransaccionKey"
    DimMoneda ||--o{ FactTransacciones : "MonedaKey"
    DimMoneda ||--o{ FactSaldosConsolidados : "MonedaKey"
    DimSaldoCuenta ||--o{ FactSaldosConsolidados : "SaldoCuentaKey"
    DimCliente ||--o{ DimCuenta : "ClienteKey"
    DimSucursal ||--o{ DimCuenta : "SucursalKey"
    DimMoneda ||--o{ DimCuenta : "MonedaKey"
    DimCuenta ||--o{ DimSaldoCuenta : "CuentaKey"

    DimFecha {
        int FechaKey PK
        date Fecha
        smallint Anio
        tinyint Mes
        bit EsFinDeMes
    }
    DimMoneda {
        int MonedaKey PK
        int IdMoneda
        char CodigoISO
        bit EsBase
    }
    DimSucursal {
        int SucursalKey PK
        varchar CodigoSucursal
        varchar Nombre
        varchar Provincia
    }
    DimTipoTransaccion {
        int TipoTransaccionKey PK
        int IdTipoTransaccion
        varchar Codigo
        char NaturalezaOrigen
    }
    DimCliente {
        int ClienteKey PK
        int IdCliente
        varchar Identificacion
        varchar Nombre
    }
    DimCuenta {
        int CuentaKey PK
        bigint IdCuenta
        int ClienteKey FK
        int SucursalKey FK
        int MonedaKey FK
    }
    DimSaldoCuenta {
        int SaldoCuentaKey PK
        int CuentaKey FK
        decimal SaldoInicial
    }
    FactTransacciones {
        bigint TransaccionKey PK
        bigint IdTransaccion
        char TipoMovimiento
        decimal MontoOriginal
        decimal TipoCambioAplicado
        decimal MontoCRC
    }
    FactSaldosConsolidados {
        bigint SaldoConsolidadoKey PK
        smallint Anio
        tinyint Mes
        decimal SaldoInicial
        decimal SaldoFinal
        decimal SaldoFinalCRC
    }
```
