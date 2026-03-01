/* ===========================================================
   CASO HOTEL "LA ÚLTIMA OPORTUNIDAD" – PRY2206 S8 
   =========================================================== */

/* ===========================================================
   PASO 0: EJECUTAR ANTES DE TODO - Variables Bind
   =========================================================== */
VAR b_fecha_proceso VARCHAR2(10);
VAR b_valor_dolar NUMBER;

-- EJECUTAR ANTES: 
EXEC :b_fecha_proceso := '18/08/2021';
EXEC :b_valor_dolar := 915;

/* ===========================================================
   PASO 1: LIMPIEZA DE TABLAS Y OBJETOS EXISTENTES
   =========================================================== */
BEGIN
   -- Limpiar tablas de resultados
   EXECUTE IMMEDIATE 'TRUNCATE TABLE DETALLE_DIARIO_HUESPEDES';
   EXECUTE IMMEDIATE 'TRUNCATE TABLE REG_ERRORES';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/


-- Eliminar triggers si existen
BEGIN
    EXECUTE IMMEDIATE 'DROP TRIGGER trg_validar_consumo';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/


BEGIN
    EXECUTE IMMEDIATE 'DROP TRIGGER trg_auditar_consumo';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/


BEGIN
    EXECUTE IMMEDIATE 'DROP TRIGGER trg_mantener_total_consumos';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/


-- Eliminar procedimientos y funciones (protegidos)
BEGIN
    EXECUTE IMMEDIATE 'DROP PROCEDURE pr_insertar_detalle';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/


BEGIN
    EXECUTE IMMEDIATE 'DROP PROCEDURE pr_procesar_cobranza';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/


BEGIN
    EXECUTE IMMEDIATE 'DROP FUNCTION fn_obtener_agencia';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/


BEGIN
    EXECUTE IMMEDIATE 'DROP FUNCTION fn_obtener_consumos';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/


BEGIN
    EXECUTE IMMEDIATE 'DROP PACKAGE pkg_cobranza_hotel';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/


-- Eliminar tipos con FORCE para romper dependencias
BEGIN
    EXECUTE IMMEDIATE 'DROP TYPE varray_tramos FORCE';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/


BEGIN
    EXECUTE IMMEDIATE 'DROP TYPE tipo_tramo FORCE';
EXCEPTION WHEN OTHERS THEN NULL;
END;
/


/* ===========================================================
   PASO 2: CREACIÓN DE TIPOS VARRAY
   =========================================================== */
CREATE OR REPLACE TYPE tipo_tramo AS OBJECT (
    id_tramo NUMBER,
    vmin_tramo NUMBER,
    vmax_tramo NUMBER,
    pct NUMBER(5,2)
);
/


CREATE OR REPLACE TYPE varray_tramos AS VARRAY(10) OF tipo_tramo;
/


/* ===========================================================
   PASO 3: PACKAGE CON VARIABLES PÚBLICAS ACTIVAS
   =========================================================== */
CREATE OR REPLACE PACKAGE pkg_cobranza_hotel AS
    -- Variable pública activa para transferir cálculos entre constructores
    v_monto_tours NUMBER(10,2);
    
    FUNCTION fn_calcular_tours(p_id_huesped NUMBER) RETURN NUMBER;
    PROCEDURE pr_set_monto_tours(p_monto NUMBER);
    FUNCTION fn_get_monto_tours RETURN NUMBER;
END pkg_cobranza_hotel;
/


CREATE OR REPLACE PACKAGE BODY pkg_cobranza_hotel AS
    
    FUNCTION fn_calcular_tours(p_id_huesped NUMBER) RETURN NUMBER IS
        v_total_tours NUMBER(10,2) := 0;
    BEGIN
        SELECT NVL(SUM(t.valor_tour * ht.num_personas), 0)
        INTO v_total_tours
        FROM huesped_tour ht
        JOIN tour t ON ht.id_tour = t.id_tour
        WHERE ht.id_huesped = p_id_huesped;
        
        -- Almacenar en variable pública para uso posterior
        v_monto_tours := v_total_tours;
        
        RETURN v_total_tours;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            v_monto_tours := 0;
            RETURN 0;
        WHEN OTHERS THEN
            v_monto_tours := 0;
            RETURN 0;
    END fn_calcular_tours;
    
    PROCEDURE pr_set_monto_tours(p_monto NUMBER) IS
    BEGIN
        v_monto_tours := p_monto;
    END pr_set_monto_tours;
    
    FUNCTION fn_get_monto_tours RETURN NUMBER IS
    BEGIN
        RETURN v_monto_tours;
    END fn_get_monto_tours;
    
END pkg_cobranza_hotel;
/


/* ===========================================================
   PASO 4: FUNCIÓN ALMACENADA - OBTENER AGENCIA
   =========================================================== */
CREATE OR REPLACE FUNCTION fn_obtener_agencia(p_id_huesped NUMBER)
RETURN VARCHAR2 IS
    v_agencia VARCHAR2(40);
    v_error VARCHAR2(300);
BEGIN
    SELECT a.nom_agencia
    INTO v_agencia
    FROM huesped h
    JOIN agencia a ON h.id_agencia = a.id_agencia
    WHERE h.id_huesped = p_id_huesped;
    
    RETURN v_agencia;
    
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        RETURN 'NO REGISTRA AGENCIA';
    WHEN OTHERS THEN
        v_error := SQLERRM;
        INSERT INTO reg_errores (id_error, nomsubprograma, msg_error)
        VALUES (sq_error.NEXTVAL, 'FN_OBTENER_AGENCIA - Huesped ID: ' || p_id_huesped, v_error);
        RETURN 'NO REGISTRA AGENCIA';
END fn_obtener_agencia;
/


/* ===========================================================
   PASO 5: FUNCIÓN ALMACENADA - OBTENER CONSUMOS
   =========================================================== */
CREATE OR REPLACE FUNCTION fn_obtener_consumos(p_id_huesped NUMBER)
RETURN NUMBER IS
    v_consumos NUMBER(10,2);
BEGIN
    SELECT NVL(monto_consumos, 0)
    INTO v_consumos
    FROM total_consumos
    WHERE id_huesped = p_id_huesped;
    
    RETURN v_consumos;
    
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        RETURN 0;
    WHEN OTHERS THEN
        RETURN 0;
END fn_obtener_consumos;
/


/* ===========================================================
   PASO 6: PROCEDIMIENTO AUXILIAR PARA INSERCIONES
   =========================================================== */
CREATE OR REPLACE PROCEDURE pr_insertar_detalle(
    p_id_huesped NUMBER,
    p_nombre VARCHAR2,
    p_agencia VARCHAR2,
    p_alojamiento NUMBER,
    p_consumos NUMBER,
    p_tours NUMBER,
    p_subtotal_pago NUMBER,
    p_descuento_consumos NUMBER,
    p_descuentos_agencia NUMBER,
    p_total NUMBER,
    p_valor_dolar NUMBER
) IS
BEGIN
    INSERT INTO detalle_diario_huespedes (
        id_huesped, nombre, agencia, alojamiento, consumos, tours,
        subtotal_pago, descuento_consumos, descuentos_agencia, total
    ) VALUES (
        p_id_huesped,
        p_nombre,
        p_agencia,
        ROUND(p_alojamiento * p_valor_dolar),
        ROUND(p_consumos * p_valor_dolar),
        ROUND(p_tours * p_valor_dolar),
        ROUND(p_subtotal_pago * p_valor_dolar),
        ROUND(p_descuento_consumos * p_valor_dolar),
        ROUND(p_descuentos_agencia * p_valor_dolar),
        ROUND(p_total * p_valor_dolar)
    );
EXCEPTION
    WHEN DUP_VAL_ON_INDEX THEN
        UPDATE detalle_diario_huespedes
        SET nombre = p_nombre,
            agencia = p_agencia,
            alojamiento = ROUND(p_alojamiento * p_valor_dolar),
            consumos = ROUND(p_consumos * p_valor_dolar),
            tours = ROUND(p_tours * p_valor_dolar),
            subtotal_pago = ROUND(p_subtotal_pago * p_valor_dolar),
            descuento_consumos = ROUND(p_descuento_consumos * p_valor_dolar),
            descuentos_agencia = ROUND(p_descuentos_agencia * p_valor_dolar),
            total = ROUND(p_total * p_valor_dolar)
        WHERE id_huesped = p_id_huesped;
END pr_insertar_detalle;
/


/* ===========================================================
   PASO 7 CORREGIDO V3: PROCEDIMIENTO PRINCIPAL
   =========================================================== */
CREATE OR REPLACE PROCEDURE pr_procesar_cobranza(
    p_fecha_proceso DATE,
    p_valor_dolar NUMBER,
    p_total_registros OUT NUMBER,
    p_total_monto OUT NUMBER
) IS
    -- Cursor principal
    CURSOR cur_huespedes_salida IS
        SELECT 
            h.id_huesped,
            h.nom_huesped || ' ' || h.appat_huesped || ' ' || h.apmat_huesped AS nombre_completo,
            h.id_agencia,
            a.nom_agencia,
            a.pct_agencia,
            r.id_reserva,
            r.estadia
        FROM huesped h
        JOIN reserva r ON h.id_huesped = r.id_huesped
        LEFT JOIN agencia a ON h.id_agencia = a.id_agencia
        WHERE r.ingreso + r.estadia = p_fecha_proceso;
    
    -- Cursor para tramos (en lugar de VARRAY)
    CURSOR cur_tramos IS
        SELECT id_tramo, vmin_tramo, vmax_tramo, pct
        FROM tramos_consumos;
    
    v_monto_tours NUMBER(10,2);
    v_monto_consumos NUMBER(10,2);
    v_valor_personas NUMBER(10,2);
    v_subtotal NUMBER(10,2);
    v_descuento_agencia NUMBER(10,2);
    v_descuento_consumos NUMBER(10,2);
    v_total NUMBER(10,2);
    v_agencia_nombre VARCHAR2(40);
    v_monto_alojamiento NUMBER(10,2);
    v_num_personas NUMBER;
    v_estadia NUMBER; -- variable local para evitar ambigüedades en SQL
BEGIN
    p_total_registros := 0;
    p_total_monto := 0;
    
    FOR reg IN cur_huespedes_salida LOOP
        -- asignar estancia a variable local
        v_estadia := NVL(reg.estadia, 0);
        
        -- Calcular monto de alojamiento 
        BEGIN
            SELECT NVL(SUM((hab.valor_habitacion + hab.valor_minibar) * v_estadia), 0)
            INTO v_monto_alojamiento
            FROM detalle_reserva dr
            JOIN habitacion hab ON dr.id_habitacion = hab.id_habitacion
            WHERE dr.id_reserva = reg.id_reserva;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                v_monto_alojamiento := 0;
        END;
        
        -- Calcular número de personas
        BEGIN
            SELECT NVL(COUNT(*), 1)
            INTO v_num_personas
            FROM detalle_reserva dr2
            WHERE dr2.id_reserva = reg.id_reserva;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                v_num_personas := 1;
        END;
        
        -- Usar función del package
        v_monto_tours := pkg_cobranza_hotel.fn_calcular_tours(reg.id_huesped);
        
        -- Verificar uso activo de variable pública
        IF pkg_cobranza_hotel.fn_get_monto_tours() != v_monto_tours THEN
            v_monto_tours := pkg_cobranza_hotel.fn_get_monto_tours();
        END IF;
        
        v_monto_consumos := fn_obtener_consumos(reg.id_huesped);
        v_valor_personas := (35000 / p_valor_dolar) * v_num_personas;
        v_subtotal := v_monto_alojamiento + v_monto_consumos + v_monto_tours + v_valor_personas;
        
        -- Calcular descuento por consumos usando cursor en lugar de VARRAY
        v_descuento_consumos := 0;
        FOR tramo IN cur_tramos LOOP
            IF v_monto_consumos BETWEEN tramo.vmin_tramo AND tramo.vmax_tramo THEN
                v_descuento_consumos := v_subtotal * (tramo.pct / 100);
                EXIT;
            END IF;
        END LOOP;
        
        -- Calcular descuento por agencia 
        v_descuento_agencia := 0;
        IF UPPER(NVL(reg.nom_agencia, 'SIN AGENCIA')) LIKE '%ALBERTI%' THEN
            v_descuento_agencia := v_subtotal * 0.12;
        END IF;
        
        v_total := v_subtotal - v_descuento_consumos - v_descuento_agencia;
        v_agencia_nombre := fn_obtener_agencia(reg.id_huesped);
        
        -- Insertar usando procedimiento auxiliar
        pr_insertar_detalle(
            reg.id_huesped,
            reg.nombre_completo,
            v_agencia_nombre,
            v_monto_alojamiento + v_valor_personas,
            v_monto_consumos,
            v_monto_tours,
            v_subtotal,
            v_descuento_consumos,
            v_descuento_agencia,
            v_total,
            p_valor_dolar
        );
        
        p_total_registros := p_total_registros + 1;
        p_total_monto := p_total_monto + (v_total * p_valor_dolar);
        
    END LOOP;
    
    COMMIT;
    
EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK;

        -- Guardar SQLERRM en variable antes de usar en INSERT (evita ORA-00984)
        DECLARE
            v_error_msg VARCHAR2(4000);
        BEGIN
            v_error_msg := SQLERRM;
            INSERT INTO reg_errores (id_error, nomsubprograma, msg_error)
            VALUES (sq_error.NEXTVAL, 'PR_PROCESAR_COBRANZA', v_error_msg);
        END;

        RAISE_APPLICATION_ERROR(-20001, 'Error en proceso de cobranza: ' || SQLERRM);
END pr_procesar_cobranza;
/


/* ===========================================================
   PASO 8: TRIGGER 1 - VALIDACIÓN DE DATOS (BEFORE)
   =========================================================== */
CREATE OR REPLACE TRIGGER trg_validar_consumo
BEFORE INSERT OR UPDATE OR DELETE ON consumo
FOR EACH ROW
BEGIN
    IF INSERTING OR UPDATING THEN
        IF :NEW.monto <= 0 THEN
            RAISE_APPLICATION_ERROR(-20101, 'El monto del consumo debe ser mayor a cero');
        END IF;
        
        DECLARE
            v_existe NUMBER;
        BEGIN
            SELECT 1 INTO v_existe FROM huesped WHERE id_huesped = :NEW.id_huesped;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20102, 'El huésped no existe en el sistema');
        END;
    END IF;
END;
/


/* ===========================================================
   PASO 9 CORREGIDO: TRIGGER 2 - AUDITORÍA (AFTER)
   =========================================================== */
CREATE OR REPLACE TRIGGER trg_auditar_consumo
AFTER INSERT OR UPDATE OR DELETE ON consumo
FOR EACH ROW
DECLARE
    v_id_error NUMBER;
BEGIN
    -- Obtener siguiente valor de secuencia
    SELECT sq_error.NEXTVAL INTO v_id_error FROM DUAL;
    
    IF INSERTING THEN
        INSERT INTO reg_errores (id_error, nomsubprograma, msg_error)
        VALUES (v_id_error, 'AUDIT_INSERT_CONSUMO', 
                'Nuevo consumo - Huésped:' || :NEW.id_huesped || 
                ' Reserva:' || :NEW.id_reserva || 
                ' Monto:' || :NEW.monto);
    ELSIF UPDATING THEN
        INSERT INTO reg_errores (id_error, nomsubprograma, msg_error)
        VALUES (v_id_error, 'AUDIT_UPDATE_CONSUMO', 
                'Consumo ID:' || :OLD.id_consumo || 
                ' Huésped:' || :NEW.id_huesped || 
                ' Monto anterior:' || :OLD.monto || 
                ' Nuevo:' || :NEW.monto);
    ELSIF DELETING THEN
        INSERT INTO reg_errores (id_error, nomsubprograma, msg_error)
        VALUES (v_id_error, 'AUDIT_DELETE_CONSUMO', 
                'Eliminado consumo ID:' || :OLD.id_consumo || 
                ' Huésped:' || :OLD.id_huesped || 
                ' Monto:' || :OLD.monto);
    END IF;
END;
/


/* ===========================================================
   PASO 10: TRIGGER 3 - INTEGRIDAD DE NEGOCIO (AFTER)
   =========================================================== */
CREATE OR REPLACE TRIGGER trg_mantener_total_consumos
AFTER INSERT OR UPDATE OR DELETE ON consumo
FOR EACH ROW
DECLARE
    v_total_actual NUMBER;
BEGIN
    IF INSERTING THEN
        BEGIN
            SELECT monto_consumos INTO v_total_actual
            FROM total_consumos WHERE id_huesped = :NEW.id_huesped;
            
            UPDATE total_consumos 
            SET monto_consumos = v_total_actual + :NEW.monto
            WHERE id_huesped = :NEW.id_huesped;
            
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                INSERT INTO total_consumos (id_huesped, monto_consumos)
                VALUES (:NEW.id_huesped, :NEW.monto);
        END;
        
    ELSIF UPDATING THEN
        UPDATE total_consumos 
        SET monto_consumos = monto_consumos - :OLD.monto + :NEW.monto
        WHERE id_huesped = :NEW.id_huesped;
        
    ELSIF DELETING THEN
        UPDATE total_consumos 
        SET monto_consumos = monto_consumos - :OLD.monto
        WHERE id_huesped = :OLD.id_huesped;
        
        DELETE FROM total_consumos 
        WHERE id_huesped = :OLD.id_huesped AND monto_consumos <= 0;
    END IF;
END;
/


/* ===========================================================
   PASO 11: BLOQUE EJECUTOR PRINCIPAL - CORREGIDO
   =========================================================== */
DECLARE
    v_total_reg NUMBER;
    v_total_monto NUMBER;
BEGIN
    DBMS_OUTPUT.PUT_LINE('========================================');
    DBMS_OUTPUT.PUT_LINE('INICIANDO PROCESO DE COBRANZA');
    DBMS_OUTPUT.PUT_LINE('Fecha: 18/08/2021');
    DBMS_OUTPUT.PUT_LINE('Valor dólar: $915');
    DBMS_OUTPUT.PUT_LINE('========================================');
    
    -- Ejecutar procedimiento principal con valores fijos (no usar bind aquí)
    pr_procesar_cobranza(TO_DATE('18/08/2021','DD/MM/YYYY'), 915, v_total_reg, v_total_monto);
    
    DBMS_OUTPUT.PUT_LINE('');
    DBMS_OUTPUT.PUT_LINE('PROCESO COMPLETADO EXITOSAMENTE');
    DBMS_OUTPUT.PUT_LINE('Total registros: ' || v_total_reg);
    DBMS_OUTPUT.PUT_LINE('Total monto: $' || TO_CHAR(v_total_monto, '999,999,999'));
    DBMS_OUTPUT.PUT_LINE('========================================');
    
EXCEPTION
    WHEN OTHERS THEN
        DBMS_OUTPUT.PUT_LINE('ERROR: ' || SQLERRM);
        RAISE;
END;
/


/* ===========================================================
   PASO 12: CONSULTAS DE VALIDACIÓN (EJECUTAR DESPUÉS)
   =========================================================== */

-- Verificar resultados principales
SELECT * FROM detalle_diario_huespedes ORDER BY id_huesped;

-- Verificar errores registrados
SELECT * FROM reg_errores ORDER BY id_error DESC;

-- Verificar totales de consumos
SELECT * FROM total_consumos ORDER BY id_huesped;

-- Resumen por agencia
SELECT agencia, COUNT(*) as cantidad, SUM(total) as total_pesos 
FROM detalle_diario_huespedes 
GROUP BY agencia ORDER BY total_pesos DESC;

