import { useState, useEffect } from 'react';
import { AlertTriangle, Loader2, XCircle } from 'lucide-react';
import VendorModal from '../VendorModal';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate } from '../../../utils/formatDate';

const MAX_REASON_LENGTH = 500;

export function RejectOrderModal({
  order,
  isOpen,
  isSubmitting = false,
  onConfirm,
  onClose,
}) {
  const [reason, setReason] = useState('');
  const [error, setError] = useState('');

  useEffect(() => {
    if (isOpen) {
      setReason('');
      setError('');
    }
  }, [isOpen, order?.id]);

  if (!order) return null;

  const handleSubmit = async (e) => {
    e.preventDefault();
    if (isSubmitting) return;

    const trimmed = reason.trim();
    if (!trimmed) {
      setError('Please enter a rejection reason before submitting.');
      return;
    }
    if (trimmed.length > MAX_REASON_LENGTH) {
      setError(`Rejection reason must be ${MAX_REASON_LENGTH} characters or fewer.`);
      return;
    }

    setError('');
    const result = await onConfirm(order, trimmed);
    if (result && !result.success) {
      setError(result.message || 'Unable to reject this order. Please try again.');
    }
  };

  return (
    <VendorModal
      isOpen={isOpen}
      onClose={() => {
        if (!isSubmitting) onClose();
      }}
      title={`Reject Order – ${order.id}`}
      subtitle="Provide a clear reason. Rejecting this order will cancel it and restore reserved stock."
      size="md"
    >
      <form onSubmit={handleSubmit} className="space-y-4 text-xs">
        {error && (
          <div className="p-3 rounded-lg bg-red-50 border border-red-200 text-red-700 font-semibold flex items-start gap-2">
            <AlertTriangle className="w-4 h-4 shrink-0 mt-0.5" />
            <span>{error}</span>
          </div>
        )}

        <div className="p-3.5 rounded-xl bg-[#F5FAF8] border border-brand-border space-y-2">
          <div className="flex items-center justify-between gap-2">
            <span className="font-bold text-sm text-[#0F766E]">{order.id}</span>
            <span className="font-mono text-[11px] text-brand-muted">
              {order.salesId || formatDate(order.orderDate)}
            </span>
          </div>
          <div className="grid grid-cols-2 gap-2 pt-1 border-t border-brand-border/70">
            <div>
              <span className="text-brand-muted block">Customer</span>
              <span className="font-semibold text-brand-text">{order.customerName}</span>
            </div>
            <div className="text-right">
              <span className="text-brand-muted block">Order Total</span>
              <span className="font-bold text-[#0F766E]">
                {formatCurrency(order.totalAmount)}
              </span>
            </div>
            <div className="col-span-2">
              <span className="text-brand-muted block">Product &amp; Quantity</span>
              <span className="font-medium text-brand-text">
                {order.product} — {order.quantity} {order.unit}
              </span>
            </div>
          </div>
        </div>

        <div>
          <div className="flex items-center justify-between mb-1.5">
            <label
              htmlFor="vendor-reject-reason"
              className="font-bold text-brand-text"
            >
              Rejection Reason <span className="text-red-600">*</span>
            </label>
            <span className="text-[11px] text-brand-muted">
              {reason.trim().length}/{MAX_REASON_LENGTH}
            </span>
          </div>
          <textarea
            id="vendor-reject-reason"
            rows={3}
            maxLength={MAX_REASON_LENGTH}
            value={reason}
            disabled={isSubmitting}
            onChange={(e) => {
              setReason(e.target.value);
              if (error) setError('');
            }}
            placeholder="e.g., Insufficient stock for requested delivery window / Delivery route unavailable"
            className="w-full px-3 py-2 text-xs rounded-xl border border-brand-border bg-white text-brand-text focus:outline-none focus:ring-2 focus:ring-red-500/40 focus:border-red-400 disabled:opacity-60"
          />
        </div>

        <div className="flex items-center justify-end gap-2 pt-3 border-t border-brand-border">
          <button
            type="button"
            onClick={onClose}
            disabled={isSubmitting}
            className="px-4 py-2 rounded-lg font-semibold border border-brand-border bg-white text-brand-text hover:bg-brand-background cursor-pointer disabled:opacity-50"
          >
            Keep Order
          </button>
          <button
            type="submit"
            disabled={isSubmitting || !reason.trim()}
            className="inline-flex items-center gap-1.5 px-4 py-2 rounded-lg font-bold bg-red-600 text-white hover:bg-red-700 transition-colors cursor-pointer disabled:opacity-50"
          >
            {isSubmitting ? (
              <>
                <Loader2 className="w-3.5 h-3.5 animate-spin" />
                <span>Rejecting Order...</span>
              </>
            ) : (
              <>
                <XCircle className="w-3.5 h-3.5" />
                <span>Confirm Rejection</span>
              </>
            )}
          </button>
        </div>
      </form>
    </VendorModal>
  );
}

export default RejectOrderModal;
