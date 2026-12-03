import { useState, useEffect } from 'react';
import { AlertTriangle, Loader2, XCircle } from 'lucide-react';
import VendorModal from '../../VendorModal';
import VendorStatusBadge from '../../VendorStatusBadge';
import { formatCurrency } from '../../../../utils/formatCurrency';
import { formatDate } from '../../../../utils/formatDate';
import { MAX_REJECTION_REASON_LENGTH } from '../../../../services/vendorOrdersService';

export function VendorOrderRejectModal({
  order,
  isOpen,
  onClose,
  onConfirmReject,
  isSubmitting = false,
  apiError = '',
}) {
  const [reason, setReason] = useState('');
  const [validationError, setValidationError] = useState('');

  useEffect(() => {
    if (isOpen && order) {
      setReason('');
      setValidationError('');
    }
  }, [isOpen, order?.id, order?.rawId]);

  if (!order) return null;

  const handleClose = () => {
    if (isSubmitting) return;
    setValidationError('');
    onClose();
  };

  const handleSubmit = async (e) => {
    e.preventDefault();
    if (isSubmitting) return;

    const trimmed = reason.trim();
    if (!trimmed) {
      setValidationError('Please enter a rejection reason before submitting.');
      return;
    }
    if (trimmed.length > MAX_REJECTION_REASON_LENGTH) {
      setValidationError(
        `Rejection reason must be ${MAX_REJECTION_REASON_LENGTH} characters or fewer.`
      );
      return;
    }

    setValidationError('');
    await onConfirmReject(order, trimmed);
  };

  return (
    <VendorModal
      isOpen={isOpen}
      onClose={handleClose}
      title={`Reject Order – ${order.orderCode || order.id}`}
      subtitle="Provide a clear reason to reject and cancel this customer order."
      size="md"
      footer={
        <div className="flex flex-wrap items-center justify-end gap-2.5 w-full">
          <button
            type="button"
            onClick={handleClose}
            disabled={isSubmitting}
            className="px-4 py-2 rounded-xl text-xs font-semibold border border-[#E2E8F0] bg-white text-[#0F172A] hover:bg-[#F8FAFC] disabled:opacity-50 transition-colors cursor-pointer"
          >
            Keep Order
          </button>
          <button
            type="submit"
            form="vendor-reject-order-form"
            disabled={isSubmitting}
            className="inline-flex items-center justify-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold bg-[#DC2626] text-white hover:bg-[#B91C1C] disabled:opacity-60 disabled:cursor-not-allowed transition-colors cursor-pointer"
          >
            {isSubmitting ? (
              <>
                <Loader2 className="w-3.5 h-3.5 animate-spin shrink-0" />
                <span>Rejecting Order...</span>
              </>
            ) : (
              <>
                <XCircle className="w-3.5 h-3.5 shrink-0" />
                <span>Confirm Reject Order</span>
              </>
            )}
          </button>
        </div>
      }
    >
      <form id="vendor-reject-order-form" onSubmit={handleSubmit} className="space-y-4">
        {/* Selected Order Summary */}
        <div className="p-4 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] space-y-2.5 text-xs">
          <div className="flex flex-wrap items-center justify-between gap-2 pb-2 border-b border-[#E2E8F0]">
            <div>
              <span className="text-[11px] text-[#64748B] block">Selected Order ID</span>
              <span className="text-sm font-bold text-[#0F766E]">
                {order.orderCode || order.id}
              </span>
            </div>
            <VendorStatusBadge status={order.orderStatus} size="xs" />
          </div>

          <div className="grid grid-cols-2 gap-3">
            <div>
              <span className="text-[#64748B] block">Customer</span>
              <span className="font-semibold text-[#0F172A]">
                {order.customerName || '—'}
              </span>
            </div>
            <div>
              <span className="text-[#64748B] block">Order Date</span>
              <span className="font-medium text-[#0F172A]">
                {formatDate(order.orderDate)}
              </span>
            </div>
            <div>
              <span className="text-[#64748B] block">Product</span>
              <span className="font-semibold text-[#0F172A]">{order.product || '—'}</span>
            </div>
            <div>
              <span className="text-[#64748B] block">Quantity &amp; Total</span>
              <span className="font-bold text-[#0F766E]">
                {order.quantity} {order.unit} • {formatCurrency(order.totalAmount)}
              </span>
            </div>
          </div>
        </div>

        {/* Warning Notice */}
        <div className="p-3.5 rounded-xl bg-[#FEF2F2] border border-[#DC2626]/20 flex items-start gap-2.5 text-xs text-[#991B1B]">
          <AlertTriangle className="w-4 h-4 text-[#DC2626] shrink-0 mt-0.5" />
          <p>
            Rejecting this order calls the backend order cancellation workflow, updates its
            status to <strong>Cancelled</strong>, saves your reason, and restores reserved
            stock if eligible.
          </p>
        </div>

        {/* Backend API Error Banner */}
        {apiError && (
          <div
            role="alert"
            className="p-3 rounded-xl bg-[#FEE2E2] border border-[#DC2626]/30 text-xs font-semibold text-[#DC2626]"
          >
            {apiError}
          </div>
        )}

        {/* Rejection Reason Field */}
        <div>
          <div className="flex items-center justify-between mb-1.5">
            <label
              htmlFor="vendor-order-reject-reason"
              className="block text-xs font-bold text-[#0F172A]"
            >
              Rejection Reason <span className="text-[#DC2626]">*</span>
            </label>
            <span className="text-[11px] text-[#64748B]">
              {reason.length} / {MAX_REJECTION_REASON_LENGTH}
            </span>
          </div>
          <textarea
            id="vendor-order-reject-reason"
            rows={3}
            maxLength={MAX_REJECTION_REASON_LENGTH}
            disabled={isSubmitting}
            value={reason}
            onChange={(e) => {
              setReason(e.target.value);
              if (validationError) setValidationError('');
            }}
            placeholder="Enter the reason for rejecting this order (e.g., Insufficient stock available, Delivery location out of service area)..."
            className="w-full px-3.5 py-2.5 text-xs rounded-xl border border-[#CBD5E1] bg-white text-[#0F172A] placeholder:text-[#94A3B8] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] disabled:bg-[#F8FAFC] disabled:opacity-70"
          />
          {validationError && (
            <p className="mt-1.5 text-xs font-semibold text-[#DC2626]">
              {validationError}
            </p>
          )}
        </div>
      </form>
    </VendorModal>
  );
}

export default VendorOrderRejectModal;
