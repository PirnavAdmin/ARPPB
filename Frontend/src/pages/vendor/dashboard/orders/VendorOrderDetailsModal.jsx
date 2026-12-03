import { useEffect, useState, useRef } from 'react';
import dayjs from 'dayjs';
import {
  MapPin,
  Package,
  CreditCard,
  CheckCircle2,
  XCircle,
  AlertCircle,
  RefreshCw,
  Loader2,
  FileText,
  User,
  ShieldCheck,
} from 'lucide-react';
import VendorModal from '../../VendorModal';
import VendorStatusBadge from '../../VendorStatusBadge';
import OrderStatusTimeline from '../../orders/OrderStatusTimeline';
import { formatCurrency, maskMobileNumber } from '../../../../utils/formatCurrency';
import { formatDate } from '../../../../utils/formatDate';
import {
  fetchVendorOrderDetailsStrict,
  isNewVendorOrder,
  getOrderAcceptanceInfo,
  getOrderRejectionInfo,
  resolveBackendOrderId,
} from '../../../../services/vendorOrdersService';

function formatDateTimeDisplay(value) {
  if (!value) return '—';
  const parsed = dayjs(value);
  if (!parsed.isValid()) return String(value);
  return parsed.format('DD MMM YYYY, hh:mm A');
}

export function VendorOrderDetailsModal({
  orderId,
  initialOrder = null,
  isOpen,
  onClose,
  onAcceptOrder = null,
  onOpenRejectModal = null,
  isActionPending = false,
}) {
  const [order, setOrder] = useState(initialOrder);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState('');
  const activeRequestRef = useRef(0);

  const loadDetails = async (targetId) => {
    if (!targetId) return;
    const reqId = ++activeRequestRef.current;
    setLoading(true);
    setError('');
    try {
      const fresh = await fetchVendorOrderDetailsStrict(targetId);
      if (activeRequestRef.current === reqId) {
        setOrder(fresh);
      }
    } catch (err) {
      if (activeRequestRef.current === reqId) {
        setError(err?.message || 'Failed to load order details.');
      }
    } finally {
      if (activeRequestRef.current === reqId) {
        setLoading(false);
      }
    }
  };

  useEffect(() => {
    if (!isOpen || !orderId) {
      setOrder(null);
      setError('');
      setLoading(false);
      return;
    }
    // Reset immediately to the selected order so another order's details are never flashed
    const matchesInitial =
      initialOrder && resolveBackendOrderId(initialOrder) === String(orderId);
    setOrder(matchesInitial ? initialOrder : null);
    loadDetails(orderId);
  }, [isOpen, orderId, initialOrder?.orderStatus, initialOrder?.updatedAt]);

  if (!isOpen) return null;

  const displayOrder = order;
  const items = Array.isArray(displayOrder?.items) ? displayOrder.items : [];
  const timeline = Array.isArray(displayOrder?.timeline) ? displayOrder.timeline : [];
  const isNew = displayOrder ? isNewVendorOrder(displayOrder) : false;
  const acceptanceInfo = displayOrder ? getOrderAcceptanceInfo(displayOrder) : null;
  const rejectionInfo = displayOrder ? getOrderRejectionInfo(displayOrder) : null;

  const locationParts = [displayOrder?.district, displayOrder?.state].filter(Boolean);

  return (
    <VendorModal
      isOpen={isOpen}
      onClose={onClose}
      title={
        displayOrder
          ? `Order Details – ${displayOrder.orderCode || displayOrder.id}`
          : 'Order Details'
      }
      subtitle={
        displayOrder
          ? `Sales Ref: ${displayOrder.salesCode || displayOrder.salesId || '—'} | Status: ${displayOrder.orderStatus}`
          : 'Fetching authoritative order details from server...'
      }
      size="xl"
      footer={
        <div className="flex flex-wrap items-center justify-between gap-2.5 w-full">
          <div className="flex flex-wrap items-center gap-2">
            {displayOrder && isNew && onAcceptOrder && (
              <button
                type="button"
                disabled={isActionPending || loading}
                onClick={() => onAcceptOrder(displayOrder)}
                className="inline-flex items-center justify-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-60 disabled:cursor-not-allowed transition-colors cursor-pointer"
              >
                {isActionPending ? (
                  <Loader2 className="w-3.5 h-3.5 animate-spin shrink-0" />
                ) : (
                  <CheckCircle2 className="w-3.5 h-3.5 shrink-0" />
                )}
                <span>Accept Order</span>
              </button>
            )}
            {displayOrder && isNew && onOpenRejectModal && (
              <button
                type="button"
                disabled={isActionPending || loading}
                onClick={() => onOpenRejectModal(displayOrder)}
                className="inline-flex items-center justify-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold border border-[#DC2626]/30 bg-[#FEF2F2] text-[#DC2626] hover:bg-[#FEE2E2] disabled:opacity-60 disabled:cursor-not-allowed transition-colors cursor-pointer"
              >
                <XCircle className="w-3.5 h-3.5 shrink-0" />
                <span>Reject Order</span>
              </button>
            )}
          </div>

          <button
            type="button"
            onClick={onClose}
            className="px-4 py-2 rounded-xl text-xs font-semibold border border-[#E2E8F0] bg-white text-[#0F172A] hover:bg-[#F8FAFC] transition-colors cursor-pointer"
          >
            Close
          </button>
        </div>
      }
    >
      {/* Loading State */}
      {loading && !displayOrder && (
        <div className="py-12 flex flex-col items-center justify-center gap-3 text-xs text-[#64748B]">
          <Loader2 className="w-7 h-7 animate-spin text-[#0F766E]" />
          <span className="font-medium">Loading order details from server...</span>
        </div>
      )}

      {/* Error State */}
      {error && (
        <div className="mb-4 p-4 rounded-xl bg-[#FEE2E2] border border-[#DC2626]/25 text-xs text-[#DC2626] flex flex-col sm:flex-row sm:items-center justify-between gap-3">
          <div className="flex items-start gap-2 font-semibold">
            <AlertCircle className="w-4 h-4 shrink-0 mt-0.5" />
            <span>{error}</span>
          </div>
          <button
            type="button"
            onClick={() => loadDetails(orderId)}
            className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-white border border-[#DC2626]/30 text-[#DC2626] font-bold hover:bg-red-50 cursor-pointer shrink-0"
          >
            <RefreshCw className="w-3.5 h-3.5" />
            <span>Retry</span>
          </button>
        </div>
      )}

      {displayOrder && (
        <div className="space-y-5">
          {/* Refreshing indicator when updating cached preview */}
          {loading && (
            <div className="px-3.5 py-2 rounded-xl bg-[#CCFBF1]/50 border border-[#14B8A6]/30 text-xs text-[#0F766E] flex items-center gap-2 font-medium">
              <Loader2 className="w-3.5 h-3.5 animate-spin shrink-0" />
              <span>Syncing latest order details from backend...</span>
            </div>
          )}

          {/* Top Summary Strip */}
          <div className="p-4 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] grid grid-cols-2 sm:grid-cols-4 gap-4 text-xs">
            <div>
              <span className="text-[#64748B] block mb-0.5">Order ID</span>
              <span className="font-bold text-sm text-[#0F766E]">
                {displayOrder.orderCode || displayOrder.id}
              </span>
            </div>
            <div>
              <span className="text-[#64748B] block mb-0.5">Order Date &amp; Time</span>
              <span className="font-semibold text-[#0F172A]">
                {displayOrder.createdAt
                  ? formatDateTimeDisplay(displayOrder.createdAt)
                  : formatDate(displayOrder.orderDate)}
              </span>
            </div>
            <div>
              <span className="text-[#64748B] block mb-1">Order Status</span>
              <VendorStatusBadge status={displayOrder.orderStatus} size="xs" />
            </div>
            <div>
              <span className="text-[#64748B] block mb-1">Payment &amp; OTP</span>
              <div className="flex flex-wrap items-center gap-1.5">
                {displayOrder.paymentStatus && (
                  <VendorStatusBadge status={displayOrder.paymentStatus} size="xs" />
                )}
                {displayOrder.otpStatus && (
                  <VendorStatusBadge status={displayOrder.otpStatus} size="xs" />
                )}
              </div>
            </div>
          </div>

          {/* Pending OTP notice for New orders */}
          {displayOrder.orderStatus === 'New' && displayOrder.otpStatus !== 'Verified' && (
            <div className="p-3.5 rounded-xl bg-[#FEF3C7] border border-[#D97706]/25 flex items-start gap-2.5 text-xs text-[#92400E]">
              <ShieldCheck className="w-4 h-4 text-[#D97706] shrink-0 mt-0.5" />
              <div>
                <span className="font-bold block">Customer OTP Confirmation Pending</span>
                <span>
                  This order is awaiting OTP confirmation ({displayOrder.otpId || 'Pending'}).
                  The backend requires OTP verification before transitioning a New order into
                  fulfilment.
                </span>
              </div>
            </div>
          )}

          {/* Rejection Reason Callout (only if returned by backend) */}
          {rejectionInfo && (
            <div className="p-4 rounded-xl bg-[#FEF2F2] border border-[#DC2626]/25 flex items-start gap-2.5 text-xs text-[#991B1B]">
              <XCircle className="w-4 h-4 text-[#DC2626] shrink-0 mt-0.5" />
              <div className="space-y-1">
                <span className="font-bold text-sm text-[#DC2626] block">
                  Order Cancelled / Rejected
                </span>
                <p>
                  <strong>Reason:</strong>{' '}
                  {rejectionInfo.reason || 'No rejection reason recorded by server.'}
                </p>
                {rejectionInfo.timestamp && (
                  <p className="text-[11px] text-[#7F1D1D]">
                    Recorded at: {formatDateTimeDisplay(rejectionInfo.timestamp)}
                  </p>
                )}
              </div>
            </div>
          )}

          {/* Acceptance Info Callout (only if returned by backend) */}
          {acceptanceInfo && (
            <div className="p-3.5 rounded-xl bg-[#CCFBF1]/45 border border-[#14B8A6]/35 flex items-start gap-2.5 text-xs text-[#0F766E]">
              <CheckCircle2 className="w-4 h-4 text-[#0F766E] shrink-0 mt-0.5" />
              <div className="space-y-0.5">
                <span className="font-bold block">
                  Order Accepted into Fulfilment ({displayOrder.orderStatus})
                </span>
                {acceptanceInfo.timestamp && (
                  <span className="text-[11px] text-[#115E59] block">
                    Updated at: {formatDateTimeDisplay(acceptanceInfo.timestamp)}
                  </span>
                )}
                {acceptanceInfo.note && (
                  <span className="text-[11px] text-[#115E59] block">
                    {acceptanceInfo.note}
                  </span>
                )}
              </div>
            </div>
          )}

          {/* Customer, Delivery & Financial Info Grid */}
          <div className="grid grid-cols-1 md:grid-cols-2 gap-4 text-xs">
            {/* Customer & Delivery Information */}
            <div className="p-4 rounded-xl border border-[#E2E8F0] bg-white space-y-2.5">
              <h4 className="font-bold text-sm text-[#0F766E] flex items-center gap-1.5">
                <User className="w-4 h-4 shrink-0" />
                <span>Customer &amp; Delivery Information</span>
              </h4>
              <div className="grid grid-cols-2 gap-2.5">
                <div>
                  <span className="text-[#64748B] block">Customer Name</span>
                  <span className="font-semibold text-[#0F172A]">
                    {displayOrder.customerName || '—'}
                  </span>
                </div>
                {displayOrder.businessName && (
                  <div>
                    <span className="text-[#64748B] block">Business Name</span>
                    <span className="font-medium text-[#0F172A]">
                      {displayOrder.businessName}
                    </span>
                  </div>
                )}
                {displayOrder.customerId && (
                  <div>
                    <span className="text-[#64748B] block">Customer Code</span>
                    <span className="font-mono font-medium text-[#0F172A]">
                      {displayOrder.customerId}
                    </span>
                  </div>
                )}
                {displayOrder.mobileNumber && (
                  <div>
                    <span className="text-[#64748B] block">Contact</span>
                    <span className="font-medium text-[#0F172A]">
                      {maskMobileNumber(displayOrder.mobileNumber)}
                    </span>
                  </div>
                )}
              </div>

              {displayOrder.deliveryAddress && (
                <div className="pt-2 border-t border-[#E2E8F0]">
                  <span className="text-[#64748B] flex items-center gap-1 mb-0.5">
                    <MapPin className="w-3.5 h-3.5 text-[#0F766E]" />
                    Delivery Address
                  </span>
                  <span className="font-medium text-[#0F172A] block">
                    {displayOrder.deliveryAddress}
                  </span>
                  {locationParts.length > 0 && (
                    <span className="text-[11px] text-[#64748B]">
                      {locationParts.join(', ')}
                    </span>
                  )}
                </div>
              )}

              <div className="pt-2 border-t border-[#E2E8F0] grid grid-cols-2 gap-2.5">
                {displayOrder.expectedDeliveryDate && (
                  <div>
                    <span className="text-[#64748B] block">Expected Delivery</span>
                    <span className="font-semibold text-[#0F766E]">
                      {formatDate(displayOrder.expectedDeliveryDate)}
                    </span>
                  </div>
                )}
                {displayOrder.expectedPaymentDate && (
                  <div>
                    <span className="text-[#64748B] block">Expected Payment</span>
                    <span className="font-medium text-[#0F172A]">
                      {formatDate(displayOrder.expectedPaymentDate)}
                    </span>
                  </div>
                )}
                {displayOrder.paymentTerms && (
                  <div>
                    <span className="text-[#64748B] block">Payment Terms</span>
                    <span className="font-medium text-[#0F172A]">
                      {displayOrder.paymentTerms}
                    </span>
                  </div>
                )}
                {displayOrder.stockAllocationStage && (
                  <div>
                    <span className="text-[#64748B] block">Stock Stage</span>
                    <span className="font-semibold text-[#0F766E]">
                      {displayOrder.stockAllocationStage}
                    </span>
                  </div>
                )}
              </div>

              {displayOrder.notes && (
                <div className="pt-2 border-t border-[#E2E8F0]">
                  <span className="text-[#64748B] flex items-center gap-1 mb-0.5">
                    <FileText className="w-3.5 h-3.5 text-[#0F766E]" />
                    Order Notes
                  </span>
                  <span className="text-[#0F172A]">{displayOrder.notes}</span>
                </div>
              )}
            </div>

            {/* Financial Information (Authoritative Backend Values) */}
            <div className="p-4 rounded-xl border border-[#E2E8F0] bg-white space-y-2.5">
              <h4 className="font-bold text-sm text-[#0F766E] flex items-center gap-1.5">
                <CreditCard className="w-4 h-4 shrink-0" />
                <span>Financial Breakdown</span>
              </h4>

              <div className="space-y-2">
                <div className="flex justify-between">
                  <span className="text-[#64748B]">Subtotal</span>
                  <span className="font-semibold text-[#0F172A]">
                    {formatCurrency(displayOrder.subtotal)}
                  </span>
                </div>
                {Number(displayOrder.discount || 0) > 0 && (
                  <div className="flex justify-between">
                    <span className="text-[#64748B]">Discount</span>
                    <span className="font-semibold text-[#DC2626]">
                      - {formatCurrency(displayOrder.discount)}
                    </span>
                  </div>
                )}
                {Number(displayOrder.tax || 0) > 0 && (
                  <div className="flex justify-between">
                    <span className="text-[#64748B]">Tax</span>
                    <span className="font-semibold text-[#0F172A]">
                      + {formatCurrency(displayOrder.tax)}
                    </span>
                  </div>
                )}
                {Number(displayOrder.deliveryCharges || 0) > 0 && (
                  <div className="flex justify-between">
                    <span className="text-[#64748B]">Delivery Charges</span>
                    <span className="font-semibold text-[#0F172A]">
                      + {formatCurrency(displayOrder.deliveryCharges)}
                    </span>
                  </div>
                )}
                {Number(displayOrder.otherCharges || 0) > 0 && (
                  <div className="flex justify-between">
                    <span className="text-[#64748B]">Other Charges</span>
                    <span className="font-semibold text-[#0F172A]">
                      + {formatCurrency(displayOrder.otherCharges)}
                    </span>
                  </div>
                )}

                <div className="pt-2.5 border-t border-[#E2E8F0] flex justify-between text-sm font-extrabold text-[#0F766E]">
                  <span>Grand Total</span>
                  <span>{formatCurrency(displayOrder.totalAmount)}</span>
                </div>

                <div className="pt-2 border-t border-[#E2E8F0] space-y-1.5">
                  <div className="flex justify-between">
                    <span className="text-[#64748B]">Amount Received</span>
                    <span className="font-semibold text-[#16A34A]">
                      {formatCurrency(displayOrder.amountReceived ?? 0)}
                    </span>
                  </div>
                  <div className="flex justify-between">
                    <span className="text-[#64748B]">Balance Due</span>
                    <span className="font-semibold text-[#0F172A]">
                      {formatCurrency(displayOrder.dueAmount ?? 0)}
                    </span>
                  </div>
                </div>

                {displayOrder.deliveredAt && (
                  <div className="pt-2 border-t border-[#E2E8F0] flex justify-between">
                    <span className="text-[#64748B]">Delivered At</span>
                    <span className="font-medium text-[#0F172A]">
                      {formatDateTimeDisplay(displayOrder.deliveredAt)}
                    </span>
                  </div>
                )}

                {displayOrder.updatedAt && (
                  <div className="flex justify-between">
                    <span className="text-[#64748B]">Last Updated</span>
                    <span className="font-medium text-[#64748B]">
                      {formatDateTimeDisplay(displayOrder.updatedAt)}
                    </span>
                  </div>
                )}
              </div>
            </div>
          </div>

          {/* Ordered Items Table */}
          <div className="rounded-xl border border-[#E2E8F0] bg-white overflow-hidden">
            <div className="px-4 py-3 bg-[#F8FAFC] border-b border-[#E2E8F0] flex items-center justify-between">
              <h4 className="text-xs font-bold text-[#0F766E] flex items-center gap-1.5">
                <Package className="w-4 h-4 shrink-0" />
                <span>Ordered Items ({items.length})</span>
              </h4>
              <span className="text-[11px] text-[#64748B]">
                Total Qty: <strong className="text-[#0F172A]">{displayOrder.quantity} {displayOrder.unit}</strong>
              </span>
            </div>

            {items.length > 0 ? (
              <div className="overflow-x-auto">
                <table className="w-full text-left border-collapse text-xs">
                  <thead>
                    <tr className="bg-[#CCFBF1]/40 border-b border-[#E2E8F0] text-[#0F766E]">
                      <th className="px-4 py-2.5 font-bold">Product</th>
                      <th className="px-4 py-2.5 font-bold">Batch / Ref</th>
                      <th className="px-4 py-2.5 font-bold text-right">Quantity</th>
                      <th className="px-4 py-2.5 font-bold">Unit</th>
                      <th className="px-4 py-2.5 font-bold text-right">Unit Price</th>
                      <th className="px-4 py-2.5 font-bold text-right">Item Total</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-[#E2E8F0]">
                    {items.map((item, idx) => (
                      <tr key={item.id || `${item.finishedBatchId}-${idx}`} className="hover:bg-[#F8FAFC]">
                        <td className="px-4 py-2.5 font-semibold text-[#0F172A]">
                          {item.productName || '—'}
                        </td>
                        <td className="px-4 py-2.5 font-mono text-[11px] text-[#64748B]">
                          {item.batchCode || item.batchNumber || item.processingBatchRef || '—'}
                        </td>
                        <td className="px-4 py-2.5 text-right font-semibold text-[#0F172A]">
                          {item.quantity ?? item.sellingQuantity ?? 0}
                        </td>
                        <td className="px-4 py-2.5 text-[#64748B]">
                          {item.unit || displayOrder.unit || '—'}
                        </td>
                        <td className="px-4 py-2.5 text-right font-medium text-[#0F172A]">
                          {formatCurrency(item.pricePerUnit ?? item.unitPrice ?? 0)}
                        </td>
                        <td className="px-4 py-2.5 text-right font-bold text-[#0F766E]">
                          {formatCurrency(item.lineTotal ?? item.subtotal ?? 0)}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ) : (
              <div className="p-4 text-xs text-[#64748B]">
                Product summary: <strong className="text-[#0F172A]">{displayOrder.product || '—'}</strong> ({displayOrder.quantity} {displayOrder.unit} × {formatCurrency(displayOrder.price)})
              </div>
            )}
          </div>

          {/* Order Status Timeline */}
          <OrderStatusTimeline
            currentStatus={displayOrder.orderStatus}
            timeline={timeline}
            cancellationReason={displayOrder.cancelReason || displayOrder.cancellationReason || ''}
          />
        </div>
      )}
    </VendorModal>
  );
}

export default VendorOrderDetailsModal;
