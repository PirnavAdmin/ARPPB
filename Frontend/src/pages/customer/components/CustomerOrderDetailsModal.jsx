import { useState, useEffect } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  CheckCircle2,
  Circle,
  XCircle,
  Clock,
  MapPin,
  Package,
  ShieldCheck,
  Calendar,
  Download,
  FileText,
  Loader2,
  Truck,
} from 'lucide-react';
import CustomerModal from './CustomerModal';
import CustomerStatusBadge from './CustomerStatusBadge';
import LiveVehicleTrackingSection from './LiveVehicleTrackingSection';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate } from '../../../utils/formatDate';
import { API_BASE_URL, getStoredAuthToken } from '../../../API/Config';

const PIPELINE_STEPS = [
  'New',
  'Confirmed',
  'Processing',
  'Packed',
  'Shipped',
  'Delivered',
  'Completed',
];

export function CustomerOrderDetailsModal({
  order,
  isOpen,
  onClose,
  onViewInvoice,
  onDownloadInvoice,
  isDownloadingInvoice = false,
}) {
  const navigate = useNavigate();
  const [tracking, setTracking] = useState(null);
  const [trackingLoading, setTrackingLoading] = useState(false);

  useEffect(() => {
    if (!isOpen || !order) {
      setTracking(null);
      return;
    }
    const orderKey = order.rawId || order.id || order.orderId;
    if (!orderKey) return;
    const txnCode = order.transactionCode || order.transactionId || '';
    const qs = txnCode ? `?txn=${encodeURIComponent(txnCode)}` : '';

    let cancelled = false;
    setTrackingLoading(true);
    const token = getStoredAuthToken('Customer') || '';
    fetch(`${API_BASE_URL}/api/v1/customer/orders/${encodeURIComponent(orderKey)}/tracking${qs}`, {
      headers: token ? { Authorization: `Bearer ${token}` } : {},
    })
      .then((res) => (res.ok ? res.json() : null))
      .then((json) => {
        if (!cancelled) {
          setTracking(json?.data || null);
        }
      })
      .catch(() => {
        if (!cancelled) setTracking(null);
      })
      .finally(() => {
        if (!cancelled) setTrackingLoading(false);
      });

    return () => {
      cancelled = true;
    };
  }, [isOpen, order]);

  if (!order) return null;

  const isCancelled = ['Cancelled', 'Rejected'].includes(order.orderStatus);
  const terminalLabel = order.orderStatus === 'Rejected' ? 'Order Rejected' : 'Order Cancelled';
  const currentIdx = PIPELINE_STEPS.indexOf(order.orderStatus);
  const timeline = order.timeline || [];
  const hasInvoiceReference = Boolean(order.orderId || order.saleCode || order.id);

  return (
    <CustomerModal
      isOpen={isOpen}
      onClose={onClose}
      title={`Order Details – ${order.id}`}
      subtitle={`Transaction Reference: ${order.transactionId || '—'} | Status: ${order.orderStatus}`}
      size="xl"
      footer={
        <div className="flex flex-wrap items-center justify-between w-full gap-2">
          <div className="flex flex-wrap items-center gap-2">
            {!['Cancelled', 'Rejected'].includes(order.orderStatus) && (
              <div className="flex flex-nowrap items-center gap-2">
                <button
                  type="button"
                  onClick={() => onViewInvoice?.(order)}
                  disabled={!hasInvoiceReference}
                  title={hasInvoiceReference ? 'View invoice' : 'Invoice unavailable for this order'}
                  className="h-9 inline-flex items-center justify-center gap-1.5 px-1.5 sm:px-3.5 text-[11px] sm:text-xs font-bold whitespace-nowrap rounded-xl bg-white text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#CCFBF1] disabled:opacity-50 disabled:cursor-not-allowed transition-colors cursor-pointer"
                >
                  <FileText className="w-4 h-4" />
                  <span>View Invoice</span>
                </button>
                <button
                  type="button"
                  onClick={() => onDownloadInvoice?.(order)}
                  disabled={isDownloadingInvoice}
                  className="h-9 inline-flex items-center justify-center gap-1.5 px-1.5 sm:px-3.5 text-[11px] sm:text-xs font-bold whitespace-nowrap rounded-xl bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white disabled:opacity-60 transition-colors cursor-pointer"
                >
                  {isDownloadingInvoice ? (
                    <Loader2 className="w-4 h-4 animate-spin" />
                  ) : (
                    <Download className="w-4 h-4" />
                  )}
                  <span>{isDownloadingInvoice ? 'Saving...' : 'Download Invoice'}</span>
                </button>
              </div>
            )}
            {order.orderStatus === 'New' && (
              <button
                type="button"
                onClick={() => {
                  onClose();
                  navigate('/customer/confirmations');
                }}
                className="inline-flex items-center gap-1.5 px-3.5 py-2 text-xs font-bold rounded-xl bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
              >
                <ShieldCheck className="w-4 h-4" />
                <span>Go to OTP Confirmations</span>
              </button>
            )}
          </div>
          <button
            type="button"
            onClick={onClose}
            className="px-4 py-2 text-xs font-semibold rounded-xl border border-[#E2E8F0] bg-white text-[#0F172A] hover:bg-[#F8FAFC] cursor-pointer"
          >
            Close
          </button>
        </div>
      }
    >
      <div className="space-y-5">
        {/* 7-Stage Fulfilment Pipeline Stepper */}
        <div className="p-4 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0]">
          <div className="flex items-center justify-between mb-3">
            <span className="text-xs font-bold uppercase tracking-wider text-[#0F172A]">
              Order Fulfilment Pipeline
            </span>
            {isCancelled ? (
              <span className="inline-flex items-center gap-1 text-xs font-bold text-[#DC2626]">
                <XCircle className="w-4 h-4" />
                {terminalLabel}
              </span>
            ) : (
              <span className="text-xs font-semibold text-[#0F766E]">
                Stage {Math.max(1, currentIdx + 1)} of {PIPELINE_STEPS.length}:{' '}
                <strong>{order.orderStatus}</strong>
              </span>
            )}
          </div>

          <div className="grid grid-cols-2 sm:grid-cols-7 gap-2">
            {PIPELINE_STEPS.map((step, idx) => {
              const isCompleted = !isCancelled && idx <= currentIdx;
              const isCurrent = !isCancelled && idx === currentIdx;
              const log = timeline.find((t) => t.status === step);

              return (
                <div
                  key={step}
                  className={`p-2.5 rounded-lg border text-xs transition-all ${
                    isCurrent
                      ? 'bg-[#CCFBF1] border-[#0F766E] text-[#0F766E] shadow-xs'
                      : isCompleted
                      ? 'bg-emerald-50/80 border-emerald-200 text-emerald-900'
                      : 'bg-white border-[#E2E8F0] text-[#64748B] opacity-75'
                  }`}
                >
                  <div className="flex items-center gap-1.5 font-bold mb-1">
                    {isCompleted ? (
                      <CheckCircle2
                        className={`w-4 h-4 shrink-0 ${
                          isCurrent ? 'text-[#0F766E]' : 'text-[#16A34A]'
                        }`}
                      />
                    ) : (
                      <Circle className="w-3.5 h-3.5 shrink-0 text-[#64748B]" />
                    )}
                    <span className="truncate">{step}</span>
                  </div>
                  <div className="text-[10px] leading-tight truncate opacity-80">
                    {log ? log.timestamp : isCompleted ? 'Completed' : 'Pending'}
                  </div>
                </div>
              );
            })}
          </div>

          {isCancelled && (
            <div className="mt-3 p-3 rounded-lg bg-[#FEE2E2] border border-[#DC2626]/20 text-xs text-[#DC2626] flex items-start gap-2">
              <XCircle className="w-4 h-4 shrink-0 mt-0.5" />
              <div>
                <span className="font-bold block">{terminalLabel}</span>
                <span>
                  {order.rejectionReason ||
                    order.cancellationReason ||
                    'This order was cancelled or rejected prior to dispatch.'}
                </span>
              </div>
            </div>
          )}
        </div>

        {/* Delivery, Product & Financial Info Grid */}
        <div className="grid grid-cols-1 md:grid-cols-3 gap-4 text-xs">
          <div className="p-4 rounded-xl border border-[#E2E8F0] bg-[#F8FAFC]/60 space-y-2">
            <h4 className="font-bold text-[#0F172A] flex items-center gap-1.5">
              <MapPin className="w-4 h-4 text-[#0F766E]" />
              Delivery &amp; Reference
            </h4>
            <div>
              <span className="text-[#64748B] block">Order Reference</span>
              <span className="font-bold text-[#0F766E]">{order.id}</span>
            </div>
            <div>
              <span className="text-[#64748B] block">Seller</span>
              <div className="flex flex-wrap items-center gap-1.5 mt-0.5">
                <span className="font-semibold text-[#0F172A]">{order.sellerName || 'Verified Seller'}</span>
                <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#CCFBF1] text-[#0F766E]">
                  {order.sellerType || 'Vendor'}
                </span>
              </div>
            </div>
            <div>
              <span className="text-[#64748B] block">Category</span>
              <span className="font-semibold text-[#0F766E]">{order.category}</span>
            </div>
            <div>
              <span className="text-[#64748B] block flex items-center gap-1">
                <MapPin className="w-3 h-3 text-[#0F766E]" /> Delivery Address
              </span>
              <span className="font-medium text-[#0F172A]">
                {order.deliveryAddress}
              </span>
            </div>
          </div>

          <div className="p-4 rounded-xl border border-[#E2E8F0] bg-[#F8FAFC]/60 space-y-2">
            <h4 className="font-bold text-[#0F172A] flex items-center gap-1.5">
              <Package className="w-4 h-4 text-[#0F766E]" />
              Product & Schedule
            </h4>
            <div>
              <span className="text-[#64748B] block">Product</span>
              <span className="font-bold text-[#0F766E]">{order.product}</span>
            </div>
            <div>
              <span className="text-[#64748B] block">Batch / Lot Reference</span>
              <span className="font-mono font-semibold text-[#0F172A]">
                {order.batchReference || 'Standard Lot'}
              </span>
            </div>
            <div className="grid grid-cols-2 gap-2">
              <div>
                <span className="text-[#64748B] block">Quantity</span>
                <span className="font-bold text-[#0F172A]">
                  {order.quantity} {order.unit}
                </span>
              </div>
              <div>
                <span className="text-[#64748B] block">Order Date</span>
                <span className="font-medium">{formatDate(order.orderDate)}</span>
              </div>
            </div>
            <div className="grid grid-cols-2 gap-2">
              <div>
                <span className="text-[#64748B] block">Expected Delivery</span>
                <span className="font-semibold text-[#0F766E] inline-flex items-center gap-1">
                  <Calendar className="w-3 h-3" />
                  {formatDate(order.expectedDeliveryDate)}
                </span>
              </div>
              <div>
                <span className="text-[#64748B] block">Expected Payment</span>
                <span className="font-semibold text-[#0F172A]">
                  {formatDate(order.expectedPaymentDate)}
                </span>
              </div>
            </div>
          </div>

          <div className="p-4 rounded-xl border border-[#E2E8F0] bg-[#F8FAFC]/60 space-y-2">
            <h4 className="font-bold text-[#0F172A] flex items-center gap-1.5">
              <CheckCircle2 className="w-4 h-4 text-[#0F766E]" />
              Order Summary
            </h4>
            <div className="flex justify-between">
              <span className="text-[#64748B]">Unit Price</span>
              <span className="font-semibold">
                {formatCurrency(order.unitPrice)} / {order.unit}
              </span>
            </div>
            <div className="flex justify-between">
              <span className="text-[#64748B]">Ordered Quantity</span>
              <span className="font-semibold">
                {order.quantity} {order.unit}
              </span>
            </div>
            <div className="pt-2 border-t border-[#E2E8F0] flex justify-between text-sm font-extrabold text-[#0F766E]">
              <span>Total Amount</span>
              <span>{formatCurrency(order.totalAmount)}</span>
            </div>
            <div className="pt-2 flex items-center justify-between">
              <span className="text-[#64748B]">Order Status:</span>
              <CustomerStatusBadge status={order.orderStatus} size="xs" />
            </div>
            {order.transactionId && (
              <div className="flex items-center justify-between">
                <span className="text-[#64748B]">Transaction ID:</span>
                <span className="font-mono font-bold text-[#0F766E]">
                  {order.transactionId}
                </span>
              </div>
            )}
          </div>
        </div>

        {/* Multi-Seller Order Items Breakdown (when available) */}
        {Array.isArray(order.items) && order.items.length > 0 && (
          <div className="rounded-xl border border-[#E2E8F0] overflow-hidden text-xs">
            <div className="px-4 py-2.5 bg-[#F8FAFC] border-b border-[#E2E8F0] font-bold text-[#0F172A]">
              Ordered Items &amp; Sellers ({order.items.length})
            </div>
            <div className="overflow-x-auto">
              <table className="w-full text-left border-collapse">
                <thead>
                  <tr className="bg-[#CCFBF1]/35 border-b border-[#E2E8F0] text-[#0F766E]">
                    <th className="px-3.5 py-2 font-bold">Product</th>
                    <th className="px-3.5 py-2 font-bold">Seller</th>
                    <th className="px-3.5 py-2 font-bold">Qty</th>
                    <th className="px-3.5 py-2 font-bold text-right">Unit Price</th>
                    <th className="px-3.5 py-2 font-bold text-right">Line Total</th>
                    <th className="px-3.5 py-2 font-bold">Status</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-[#E2E8F0]">
                  {order.items.map((item, idx) => (
                    <tr key={item.id || idx}>
                      <td className="px-3.5 py-2 font-semibold text-[#0F172A]">{item.productName}</td>
                      <td className="px-3.5 py-2">
                        <span className="font-medium text-[#0F172A] mr-1.5">{item.sellerName}</span>
                        <span className="px-1.5 py-0.5 rounded-full text-[10px] font-bold bg-[#CCFBF1] text-[#0F766E]">
                          {item.sellerType}
                        </span>
                      </td>
                      <td className="px-3.5 py-2">{item.quantity} {item.unit}</td>
                      <td className="px-3.5 py-2 text-right">{formatCurrency(item.pricePerUnit)}</td>
                      <td className="px-3.5 py-2 text-right font-bold text-[#0F766E]">{formatCurrency(item.lineTotal)}</td>
                      <td className="px-3.5 py-2"><CustomerStatusBadge status={item.itemStatus || order.orderStatus} size="xs" /></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>
        )}

        {/* Delivery Tracking (Read-Only) */}
        <div className="p-4 rounded-xl border border-[#E2E8F0] bg-white space-y-3">
          <div className="flex items-center justify-between">
            <h4 className="text-xs font-bold text-[#0F172A] flex items-center gap-1.5">
              <Truck className="w-3.5 h-3.5 text-[#0F766E]" />
              Delivery Tracking
            </h4>
            {trackingLoading && (
              <span className="text-[11px] text-[#64748B] flex items-center gap-1">
                <Loader2 className="w-3 h-3 animate-spin" />
                Loading...
              </span>
            )}
          </div>

          <div className="grid grid-cols-2 sm:grid-cols-4 gap-2">
            {(tracking?.milestones || [
              { key: 'accepted', label: 'Order Accepted', completed: false, timestamp: null },
              { key: 'transport_added', label: 'Transport Details Added', completed: false, timestamp: null },
              { key: 'dispatched', label: 'Dispatched', completed: false, timestamp: null },
              { key: 'delivered', label: 'Delivered', completed: false, timestamp: null },
            ]).map((step) => (
              <div
                key={step.key}
                className={`p-2.5 rounded-lg border text-xs ${
                  step.completed
                    ? 'border-[#14B8A6] bg-[#F0FDFA] text-[#0F766E]'
                    : 'border-[#E2E8F0] bg-[#F8FAFC] text-[#64748B]'
                }`}
              >
                <div className="flex items-center gap-1.5 font-semibold">
                  {step.completed ? (
                    <CheckCircle2 className="w-3.5 h-3.5 shrink-0 text-[#0F766E]" />
                  ) : (
                    <Circle className="w-3.5 h-3.5 shrink-0 text-[#94A3B8]" />
                  )}
                  <span>{step.label}</span>
                </div>
                <div className="mt-1 text-[10px] font-mono">
                  {step.timestamp ? formatDate(step.timestamp) : 'Pending'}
                </div>
              </div>
            ))}
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-2 md:grid-cols-4 gap-2.5 pt-1 text-xs">
            <div className="p-2 rounded-lg bg-[#F8FAFC] border border-[#E2E8F0]">
              <span className="text-[10px] text-[#64748B] block">Transporter Name</span>
              <span className="font-semibold text-[#0F172A]">{tracking?.transporterName || 'Pending'}</span>
            </div>
            <div className="p-2 rounded-lg bg-[#F8FAFC] border border-[#E2E8F0]">
              <span className="text-[10px] text-[#64748B] block">Vehicle Number</span>
              <span className="font-semibold text-[#0F172A]">{tracking?.vehicleNumber || 'Pending'}</span>
            </div>
            <div className="p-2 rounded-lg bg-[#F8FAFC] border border-[#E2E8F0]">
              <span className="text-[10px] text-[#64748B] block">Driver Name</span>
              <span className="font-semibold text-[#0F172A]">{tracking?.driverName || 'Pending'}</span>
            </div>
            <div className="p-2 rounded-lg bg-[#F8FAFC] border border-[#E2E8F0]">
              <span className="text-[10px] text-[#64748B] block">Driver Contact</span>
              <span className="font-semibold text-[#0F172A]">{tracking?.driverContact || 'Pending'}</span>
            </div>
            <div className="p-2 rounded-lg bg-[#F8FAFC] border border-[#E2E8F0]">
              <span className="text-[10px] text-[#64748B] block">LR / Consignment No.</span>
              <span className="font-semibold text-[#0F172A]">{tracking?.lrNumber || 'Pending'}</span>
            </div>
            <div className="p-2 rounded-lg bg-[#F8FAFC] border border-[#E2E8F0]">
              <span className="text-[10px] text-[#64748B] block">Dispatch Date</span>
              <span className="font-semibold text-[#0F172A]">{tracking?.dispatchDate || 'Pending'}</span>
            </div>
            <div className="p-2 rounded-lg bg-[#F8FAFC] border border-[#E2E8F0]">
              <span className="text-[10px] text-[#64748B] block">Expected Delivery</span>
              <span className="font-semibold text-[#0F172A]">{tracking?.expectedDeliveryDate || 'Pending'}</span>
            </div>
            <div className="p-2 rounded-lg bg-[#F8FAFC] border border-[#E2E8F0]">
              <span className="text-[10px] text-[#64748B] block">Actual Delivery</span>
              <span className="font-semibold text-[#0F172A]">
                {tracking?.actualDeliveryDate ? formatDate(tracking.actualDeliveryDate) : 'Pending'}
              </span>
            </div>
          </div>
        </div>

        {/* Chronological Timeline Log */}
        {timeline.length > 0 && (
          <div className="p-4 rounded-xl border border-[#E2E8F0] bg-white space-y-2.5">
            <h4 className="text-xs font-bold text-[#0F172A] flex items-center gap-1.5">
              <Clock className="w-3.5 h-3.5 text-[#0F766E]" />
              Chronological Status History
            </h4>
            <div className="space-y-2">
              {timeline.map((log, i) => (
                <div
                  key={`${log.status}-${i}`}
                  className="flex flex-col sm:flex-row sm:items-center justify-between gap-1 text-xs py-1.5 border-b last:border-b-0 border-[#E2E8F0]"
                >
                  <div className="flex items-center gap-2">
                    <span className="px-2 py-0.5 rounded-md bg-[#CCFBF1] text-[#0F766E] font-bold text-[11px]">
                      {log.status}
                    </span>
                    <span className="text-[#0F172A] font-medium">{log.note}</span>
                  </div>
                  <span className="text-[11px] font-mono text-[#64748B]">
                    {log.timestamp}
                  </span>
                </div>
              ))}
            </div>
          </div>
        )}
        {/* Live Vehicle Tracking */}
        <LiveVehicleTrackingSection order={order} isOpen={isOpen} />
      </div>
    </CustomerModal>
  );
}

export default CustomerOrderDetailsModal;

