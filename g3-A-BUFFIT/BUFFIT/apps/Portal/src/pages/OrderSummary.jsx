import React, { useState, useRef, useEffect } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { createOrder } from '../services/api';

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// Clave única por pedido (Idempotency-Key). crypto.randomUUID solo existe en contextos seguros
// (https o localhost), por eso hay respaldo.
const newIdempotencyKey = () =>
  (window.crypto?.randomUUID?.() || `${Date.now()}-${Math.random().toString(16).slice(2)}`);

export default function OrderSummary() {
  const isMountedRef = useRef(true);
  // Se genera una sola vez por pedido: si el estudiante vuelve a pulsar "Confirmar" tras un error,
  // se reutiliza y el servidor devuelve el pedido ya creado en vez de crear otro.
  const idempotencyKeyRef = useRef(null);
  const location = useLocation();
  const navigate = useNavigate();

  const draftOrder = location.state?.draftOrder;

  const [submitting, setSubmitting] = useState(false);
  const [completedOrder, setCompletedOrder] = useState(null);
  const [errorMsg, setErrorMsg] = useState('');

    useEffect(() => {
    // Reafirma true al montar
    isMountedRef.current = true;

    return () => {
      // Limpieza al desmontar el componente
      isMountedRef.current = false;
    };
  }, []);

  if (!draftOrder && !completedOrder) {
    return (
      <div className="container" style={{ marginTop: '50px', textAlign: 'center' }}>
        <h3>No hay ninguna orden pendiente.</h3>
        <button className="btn" onClick={() => navigate('/')} style={{ marginTop: '20px' }}>
          Volver al Inicio
        </button>
      </div>
    );
  }

  const handleConfirmarPedido = async () => {
    const MAX_RETRIES = 3;
    setSubmitting(true);
    setErrorMsg('');

    // Construcción garantizada del objeto exacto que pide Flask en @orders_bp.route("/crearOrden")
    const payload = {
      user_id: String(draftOrder.user_id || "1"),
      user_type: String(draftOrder.user_type || "ESTUDIANTE").toUpperCase(),
      dining_hall: String(draftOrder.dining_hall),
      pickup_time_slot: String(draftOrder.pickup_time_slot),
      items: draftOrder.items || []
      };

    if (!idempotencyKeyRef.current) idempotencyKeyRef.current = newIdempotencyKey();

    try {
      for (let attempt = 0; attempt <= MAX_RETRIES; attempt++) {
        try {
          const createdOrder = await createOrder(payload, idempotencyKeyRef.current);
          if (!isMountedRef.current) return;
          setCompletedOrder(createdOrder);
          return;
        } catch (err) {
          if (!isMountedRef.current) return;
          const status = err.response?.status;
          const data = err.response?.data || {};
          if (status === 429 && data.reason === 'global_capacity' && attempt < MAX_RETRIES) {
            const baseSec = Number(data.retry_after || 2);
            const jitterMs = Math.floor(Math.random() * 800) + 200; // +0.2s a +1.0s
            const waitMs = baseSec * 1000 + jitterMs;

            setErrorMsg(
              `${data.error || 'Sistema con alta demanda. '} Reintentando automáticamente (${attempt + 1}/${MAX_RETRIES})...`
            );
            await sleep(waitMs);
            if (!isMountedRef.current) return;
            continue;
          }
          // BD de pedidos en failover (503 reintentable) o sin respuesta del servidor: se reintenta
          // con la MISMA clave, así que no hay riesgo de crear el pedido dos veces (Lab 6).
          if ((status === 503 || !err.response) && attempt < MAX_RETRIES) {
            setErrorMsg(`El sistema se está recuperando de una falla. Reintentando (${attempt + 1}/${MAX_RETRIES})...`);
            await sleep(2000 * (attempt + 1));
            if (!isMountedRef.current) return;
            continue;
          }
      setErrorMsg(err.response?.data?.error || 'No se pudo registrar el pedido en el sistema.');
      return;
        }
      }   
    }finally{
      if (isMountedRef.current){setSubmitting(false);}
    }
  };

  if (completedOrder) {
    return (
      <div className="container" style={{ marginTop: '40px' }}>
        <div className="card" style={{ textAlign: 'center', borderColor: '#4CAF50' }}>
          <h2 style={{ color: '#4CAF50' }}>¡Pedido Confirmado Exitosamente! 🎉</h2>
          <p>Tu orden ha sido registrada en el Gestor de Pedidos.</p>

          <hr style={{ margin: '20px 0' }} />

          <h3>Código de Ticket: <strong>{completedOrder.order_id || completedOrder.id || 'ORD-OK'}</strong></h3>
          <p><strong>Punto de Recogida:</strong> {completedOrder.dining_hall || draftOrder.dining_hall}</p>
          <p><strong>Horario:</strong> {completedOrder.pickup_time_slot || draftOrder.pickup_time_slot}</p>

          <button className="btn" onClick={() => navigate('/mis-pedidos')} style={{ marginTop: '20px' }}>
            Volver al Menú Principal
          </button>
        </div>
      </div>
    );
  }

  const plato = draftOrder.platoVisual || {};

  return (
    <div className="container" style={{ marginTop: '40px' }}>
      <h2>Resumen de tu Orden</h2>
      <p>Revisa la composición de tu almuerzo antes de confirmar.</p>

      {errorMsg && <p style={{ color: 'red', fontWeight: 'bold' }}>{errorMsg}</p>}

      <div className="card">
        <h3>Detalle del Menú</h3>
        <ul>
          <li><strong>Proteína:</strong> {plato.proteina}</li>
          <li><strong>Carbohidrato 1:</strong> {plato.carb1}</li>
          <li><strong>Carbohidrato 2:</strong> {plato.carb2}</li>
          <li><strong>Ensalada:</strong> {plato.ensalada}</li>
          <li><strong>Bebida:</strong> {plato.bebida}</li>
          <li><strong>Sopa:</strong> {plato.sopa}</li>
          <li><strong>Postre:</strong> {plato.postre}</li>
        </ul>
      </div>

      <div className="card">
        <h3>Logística y Pago</h3>
        <p><strong>Punto de Recogida:</strong> {draftOrder.dining_hall}</p>
        <p><strong>Horario Seleccionado:</strong> {draftOrder.pickup_time_slot}</p>
        <p><strong>Tipo de Usuario:</strong> {draftOrder.user_type}</p>
        <h3 style={{ marginTop: '10px', color: '#14253f' }}>
          Total a Pagar: ${draftOrder.precio?.toLocaleString('es-CO')} COP
        </h3>
      </div>

      <div style={{ display: 'flex', gap: '15px', marginTop: '20px' }}>
        <button
          type="button"
          onClick={() => navigate('/')}
          style={{ padding: '12px 20px', background: '#ccc', border: 'none', borderRadius: '4px', cursor: 'pointer' }}
          disabled={submitting}
        >
          Modificar Selección
        </button>

        <button
          type="button"
          className="btn"
          onClick={handleConfirmarPedido}
          style={{ flex: 1, fontSize: '1.1rem' }}
          disabled={submitting}
        >
          {submitting ? 'Procesando Pedido...' : 'Confirmar Pedido'}
        </button>
      </div>
    </div>
  );
}