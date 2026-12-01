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
} from 'lucide-react';
import CustomerModal from './CustomerModal';
import CustomerStatusBadge from './CustomerStatusBadge';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate } from '../../../utils/formatDate';

const PIPELINE_STEPS = [
  'New',
  'Confirmed',
  'Processing',
  'Packed',
  'Shipped',
  'Delivered',
  'Completed',
];

export function CustomerOrderDetailsModal({ order, isOpen, onClose }) {
  const navigate = useNavigate();

  if (!order) return null;

  const isCancelled = order.orderStatus === 'Cancelled';
  const currentIdx = PIPELINE_STEPS.indexOf(order.orderStatus);
  const timeline = order.timeline || [];

  return (
    <CustomerModal
      isOpen={isOpen}
      onClose={onClose}
      title={`Order Details – ${order.id}`}
      subtitle={`Transaction Reference: ${order.transactionId || '—'} | Status: ${order.orderStatus}`}
      size="xl"
      footer={
        <div className="flex flex-wrap items-center justify-between w-full gap-2">
          <div>
            {order.orderStatus === 'New' && (
              <button
                type="button"
                onClick={() => {
                  onClose();
                  navigate('/customer/confirmations');
                }}
                className="inline-flex items-center gap-1.5 px-3.5 py-2 text-xs font-bold rounded-xl bg-brand-light text-brand-primary border border-brand-secondary/30 hover:bg-brand-primary hover:text-white transition-colors cursor-pointer"
              >
                <ShieldCheck className="w-4 h-4" />
                <span>Go to OTP Confirmations</span>
              </button>
            )}
          </div>
          <button
            type="button"
            onClick={onClose}
            className="px-4 py-2 text-xs font-semibold rounded-xl border border-brand-border bg-white text-brand-text hover:bg-brand-background cursor-pointer"
          >
            Close
          </button>
        </div>
      }
    >
      <div className="space-y-5">
        {/* 7-Stage Fulfilment Pipeline Stepper */}
        <div className="p-4 rounded-xl bg-brand-background border border-brand-border">
          <div className="flex items-center justify-between mb-3">
            <span className="text-xs font-bold uppercase tracking-wider text-brand-text">
              Order Fulfilment Pipeline
            </span>
            {isCancelled ? (
              <span className="inline-flex items-center gap-1 text-xs font-bold text-brand-error">
                <XCircle className="w-4 h-4" />
                Order Cancelled
              </span>
            ) : (
              <span className="text-xs font-semibold text-brand-primary">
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
                      ? 'bg-brand-light border-brand-primary text-brand-primary shadow-xs'
                      : isCompleted
                      ? 'bg-emerald-50/80 border-emerald-200 text-emerald-900'
                      : 'bg-white border-brand-border text-brand-muted opacity-75'
                  }`}
                >
                  <div className="flex items-center gap-1.5 font-bold mb-1">
                    {isCompleted ? (
                      <CheckCircle2
                        className={`w-4 h-4 shrink-0 ${
                          isCurrent ? 'text-brand-primary' : 'text-brand-success'
                        }`}
                      />
                    ) : (
                      <Circle className="w-3.5 h-3.5 shrink-0 text-brand-muted" />
                    )}
                    <span className="truncate">{step}</span>
                  </div>
                  <div className="text-[10px] leading-tight truncate opacity-80">
                    {log ? log.timestamp : 'Pending'}
                  </div>
                </div>
              );
            })}
          </div>

          {isCancelled && (
            <div className="mt-3 p-3 rounded-lg bg-brand-error-light border border-brand-error/20 text-xs text-brand-error flex items-start gap-2">
              <XCircle className="w-4 h-4 shrink-0 mt-0.5" />
              <div>
                <span className="font-bold block">Order Cancelled</span>
                <span>
                  {order.cancellationReason ||
                    'This order was cancelled prior to dispatch.'}
                </span>
              </div>
            </div>
          )}
        </div>

        {/* Delivery, Product & Financial Info Grid */}
        <div className="grid grid-cols-1 md:grid-cols-3 gap-4 text-xs">
          <div className="p-4 rounded-xl border border-brand-border bg-brand-background/60 space-y-2">
            <h4 className="font-bold text-brand-text flex items-center gap-1.5">
              <MapPin className="w-4 h-4 text-brand-primary" />
              Delivery &amp; Reference
            </h4>
            <div>
              <span className="text-brand-muted block">Order Reference</span>
              <span className="font-bold text-brand-primary">{order.id}</span>
            </div>
            <div>
              <span className="text-brand-muted block">Seller</span>
              <div className="flex flex-wrap items-center gap-1.5 mt-0.5">
                <span className="font-semibold text-brand-text">{order.sellerName || 'Verified Seller'}</span>
                <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-brand-light text-brand-primary">
                  {order.sellerType || 'Vendor'}
                </span>
              </div>
            </div>
            <div>
              <span className="text-brand-muted block">Category</span>
              <span className="font-semibold text-brand-primary">{order.category}</span>
            </div>
            <div>
              <span className="text-brand-muted  flex items-center gap-1">
                <MapPin className="w-3 h-3 text-brand-primary" /> Delivery Address
              </span>
              <span className="font-medium text-brand-text">
                {order.deliveryAddress}
              </span>
            </div>
          </div>

          <div className="p-4 rounded-xl border border-brand-border bg-brand-background/60 space-y-2">
            <h4 className="font-bold text-brand-text flex items-center gap-1.5">
              <Package className="w-4 h-4 text-brand-primary" />
              Product & Schedule
            </h4>
            <div>
              <span className="text-brand-muted block">Product</span>
              <span className="font-bold text-brand-primary">{order.product}</span>
            </div>
            <div>
              <span className="text-brand-muted block">Batch / Lot Reference</span>
              <span className="font-mono font-semibold text-brand-text">
                {order.batchReference || 'Standard Lot'}
              </span>
            </div>
            <div className="grid grid-cols-2 gap-2">
              <div>
                <span className="text-brand-muted block">Quantity</span>
                <span className="font-bold text-brand-text">
                  {order.quantity} {order.unit}
                </span>
              </div>
              <div>
                <span className="text-brand-muted block">Order Date</span>
                <span className="font-medium">{formatDate(order.orderDate)}</span>
              </div>
            </div>
            <div className="grid grid-cols-2 gap-2">
              <div>
                <span className="text-brand-muted block">Expected Delivery</span>
                <span className="font-semibold text-brand-primary inline-flex items-center gap-1">
                  <Calendar className="w-3 h-3" />
                  {formatDate(order.expectedDeliveryDate)}
                </span>
              </div>
              <div>
                <span className="text-brand-muted block">Expected Payment</span>
                <span className="font-semibold text-brand-text">
                  {formatDate(order.expectedPaymentDate)}
                </span>
              </div>
            </div>
          </div>

          <div className="p-4 rounded-xl border border-brand-border bg-brand-background/60 space-y-2">
            <h4 className="font-bold text-brand-text flex items-center gap-1.5">
              <CheckCircle2 className="w-4 h-4 text-brand-primary" />
              Order Summary
            </h4>
            <div className="flex justify-between">
              <span className="text-brand-muted">Unit Price</span>
              <span className="font-semibold">
                {formatCurrency(order.unitPrice)} / {order.unit}
              </span>
            </div>
            <div className="flex justify-between">
              <span className="text-brand-muted">Ordered Quantity</span>
              <span className="font-semibold">
                {order.quantity} {order.unit}
              </span>
            </div>
            <div className="pt-2 border-t border-brand-border flex justify-between text-sm font-extrabold text-brand-primary">
              <span>Total Amount</span>
              <span>{formatCurrency(order.totalAmount)}</span>
            </div>
            <div className="pt-2 flex items-center justify-between">
              <span className="text-brand-muted">Order Status:</span>
              <CustomerStatusBadge status={order.orderStatus} size="xs" />
            </div>
            {order.transactionId && (
              <div className="flex items-center justify-between">
                <span className="text-brand-muted">Transaction ID:</span>
                <span className="font-mono font-bold text-brand-primary">
                  {order.transactionId}
                </span>
              </div>
            )}
          </div>
        </div>

        {/* Multi-Seller Order Items Breakdown (when available) */}
        {Array.isArray(order.items) && order.items.length > 0 && (
          <div className="rounded-xl border border-brand-border overflow-hidden text-xs">
            <div className="px-4 py-2.5 bg-brand-background border-b border-brand-border font-bold text-brand-text">
              Ordered Items &amp; Sellers ({order.items.length})
            </div>
            <div className="overflow-x-auto">
              <table className="w-full text-left border-collapse">
                <thead>
                  <tr className="bg-brand-light/35 border-b border-brand-border text-brand-primary">
                    <th className="px-3.5 py-2 font-bold uppercase">Product</th>
                    <th className="px-3.5 py-2 font-bold uppercase">Seller</th>
                    <th className="px-3.5 py-2 font-bold uppercase">Qty</th>
                    <th className="px-3.5 py-2 font-bold uppercase text-right">Unit Price</th>
                    <th className="px-3.5 py-2 font-bold uppercase text-right">Line Total</th>
                    <th className="px-3.5 py-2 font-bold uppercase">Status</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-brand-border">
                  {order.items.map((item, idx) => (
                    <tr key={item.id || idx}>
                      <td className="px-3.5 py-2 font-semibold text-brand-text">{item.productName}</td>
                      <td className="px-3.5 py-2">
                        <span className="font-medium text-brand-text mr-1.5">{item.sellerName}</span>
                        <span className="px-1.5 py-0.5 rounded-full text-[10px] font-bold bg-brand-light text-brand-primary">
                          {item.sellerType}
                        </span>
                      </td>
                      <td className="px-3.5 py-2">{item.quantity} {item.unit}</td>
                      <td className="px-3.5 py-2 text-right">{formatCurrency(item.pricePerUnit)}</td>
                      <td className="px-3.5 py-2 text-right font-bold text-brand-primary">{formatCurrency(item.lineTotal)}</td>
                      <td className="px-3.5 py-2"><CustomerStatusBadge status={item.itemStatus || order.orderStatus} size="xs" /></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>
        )}

        {/* Chronological Timeline Log */}
        {timeline.length > 0 && (
          <div className="p-4 rounded-xl border border-brand-border bg-white space-y-2.5">
            <h4 className="text-xs font-bold text-brand-text flex items-center gap-1.5">
              <Clock className="w-3.5 h-3.5 text-brand-primary" />
              Chronological Status History
            </h4>
            <div className="space-y-2">
              {timeline.map((log, i) => (
                <div
                  key={`${log.status}-${i}`}
                  className="flex flex-col sm:flex-row sm:items-center justify-between gap-1 text-xs py-1.5 border-b last:border-b-0 border-brand-border"
                >
                  <div className="flex items-center gap-2">
                    <span className="px-2 py-0.5 rounded-md bg-brand-light text-brand-primary font-bold text-[11px]">
                      {log.status}
                    </span>
                    <span className="text-brand-text font-medium">{log.note}</span>
                  </div>
                  <span className="text-[11px] font-mono text-brand-muted">
                    {log.timestamp}
                  </span>
                </div>
              ))}
            </div>
          </div>
        )}
      </div>
    </CustomerModal>
  );
}

export default CustomerOrderDetailsModal;

