import { useMemo, useState } from 'react';
import dayjs from 'dayjs';
import {
  FileText,
  Download,
  Wallet,
  Calendar,
  Search,
  CheckCircle2,
  Clock,
  AlertCircle,
  Loader2,
  RefreshCw,
} from 'lucide-react';
import { formatCurrency } from '../../../../utils/formatCurrency';
import { formatDate } from '../../../../utils/formatDate';
import { CustomerInvoicePreviewModal } from '../../components/CustomerInvoicePreviewModal';
import { exportInvoiceElementToPdf } from '../../utils/customerInvoicePdf';
import PayRemainingAmountModal from '../../components/PayRemainingAmountModal';
import {
  buildSafeInvoiceFilename,
  enrichOrderWithPaymentsForInvoice,
} from '../../utils/customerInvoiceHelper';
import { fetchCustomerOrderById } from '../../../../services/customer/customerOrderService';
import { mapBackendOrderToUiOrder } from '../../data/customerDtoAdapter';

const DATE_PRESETS = [
  { id: 'all', label: 'All' },
  { id: 'today', label: 'Today' },
  { id: 'week', label: 'This Week' },
  { id: 'month', label: 'This Month' },
  { id: 'custom', label: 'Custom Date Range' },
];

const STATUS_FILTERS = [
  { id: 'all', label: 'All' },
  { id: 'paid', label: 'Paid' },
  { id: 'partial', label: 'Partially Paid' },
  { id: 'pending', label: 'Pending' },
];

function getNormalizedPaymentBucket(order) {
  const raw = String(order?.paymentStatus || '').trim().toLowerCase();
  const total = Number(order?.totalAmount ?? 0);
  const paid = Number(order?.verifiedPaidAmount ?? order?.paidAmount ?? 0);
  const remaining = Math.max(0, total - paid);

  if (raw === 'paid' || (total > 0 && remaining <= 0.01 && paid > 0)) {
    return 'paid';
  }
  if (raw.includes('partial') || (paid > 0 && remaining > 0.01)) {
    return 'partial';
  }
  return 'pending';
}

function getOrderAmounts(order) {
  const total = Number(order?.totalAmount ?? 0) || 0;
  const paid = Number(order?.verifiedPaidAmount ?? order?.paidAmount ?? 0) || 0;
  const remaining =
    order?.remainingAmount !== undefined && order?.remainingAmount !== null
      ? Math.max(0, Number(order.remainingAmount) || 0)
      : Math.max(0, total - paid);
  return { total, paid, remaining };
}

export default function BillingHistory({
  orders = [],
  ordersLoading = false,
  customerProfile,
  onRefreshOrders,
  onViewInvoice,
  onSubmitPaymentReference,
}) {
  const [datePreset, setDatePreset] = useState('all');
  const [customStart, setCustomStart] = useState('');
  const [customEnd, setCustomEnd] = useState('');
  const [statusFilter, setStatusFilter] = useState('all');
  const [searchText, setSearchText] = useState('');

  const [payModalOrder, setPayModalOrder] = useState(null);
  const [downloadingId, setDownloadingId] = useState(null);
  const [offscreenOrder, setOffscreenOrder] = useState(null);

  const filteredOrders = useMemo(() => {
    const now = dayjs();
    const q = searchText.trim().toLowerCase();

    return (Array.isArray(orders) ? orders : []).filter((order) => {
      // Date filter
      const rawDate = order.orderDate || order.createdAt || order.purchaseDate;
      const d = rawDate ? dayjs(rawDate) : null;
      if (datePreset !== 'all' && d && d.isValid()) {
        if (datePreset === 'today' && !d.isSame(now, 'day')) return false;
        if (datePreset === 'week' && d.isBefore(now.startOf('week'))) return false;
        if (datePreset === 'month' && !d.isSame(now, 'month')) return false;
        if (datePreset === 'custom') {
          if (customStart && d.isBefore(dayjs(customStart).startOf('day'))) return false;
          if (customEnd && d.isAfter(dayjs(customEnd).endOf('day'))) return false;
        }
      }

      // Status filter
      const bucket = getNormalizedPaymentBucket(order);
      if (statusFilter !== 'all' && bucket !== statusFilter) return false;

      // Search filter
      if (q) {
        const hay = [
          order.displayOrderId,
          order.orderId,
          order.product,
          order.productName,
          order.sellerName,
          order.sellerType,
        ]
          .filter(Boolean)
          .join(' ')
          .toLowerCase();
        if (!hay.includes(q)) return false;
      }

      return true;
    });
  }, [orders, datePreset, customStart, customEnd, statusFilter, searchText]);

  const totals = useMemo(() => {
    return filteredOrders.reduce(
      (acc, order) => {
        const { total, paid, remaining } = getOrderAmounts(order);
        acc.count += 1;
        acc.billed += total;
        acc.paid += paid;
        acc.pending += remaining;
        return acc;
      },
      { count: 0, billed: 0, paid: 0, pending: 0 }
    );
  }, [filteredOrders]);

  const handleDownloadPdf = async (row) => {
    const code = row?.displayOrderId || row?.orderId || row?.id;
    if (!code || downloadingId) return;
    setDownloadingId(row.id || code);
    try {
      let merged = row;
      try {
        const dto = await fetchCustomerOrderById(row.orderId || row.id);
        if (dto) {
          const mapped = mapBackendOrderToUiOrder(dto);
          merged = {
            ...row,
            ...mapped,
            displayOrderId: mapped?.displayOrderId || row?.displayOrderId || null,
            items:
              Array.isArray(mapped?.items) && mapped.items.length > 0
                ? mapped.items
                : row?.items || [],
          };
        }
      } catch {
        // Fallback to row
      }
      const enriched = await enrichOrderWithPaymentsForInvoice(merged);
      setOffscreenOrder(enriched);
      await new Promise((r) =>
        requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 140)))
      );
      const el = document.getElementById('arppb-invoice-offscreen-body');
      if (el) {
        await exportInvoiceElementToPdf(el, buildSafeInvoiceFilename(code));
      }
    } finally {
      setOffscreenOrder(null);
      setDownloadingId(null);
    }
  };

  return (
    <div className="space-y-4">
      {/* Summary Cards */}
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3">
        <div className="bg-white border border-[#E2E8F0] rounded-2xl p-4 shadow-2xs">
          <span className="text-[11px] font-bold uppercase tracking-wider text-[#64748B]">
            Total Bills
          </span>
          <p className="mt-1 text-2xl font-extrabold text-[#0F172A]">{totals.count}</p>
        </div>

        <div className="bg-white border border-[#E2E8F0] rounded-2xl p-4 shadow-2xs">
          <span className="text-[11px] font-bold uppercase tracking-wider text-[#64748B]">
            Total Billed Amount
          </span>
          <p className="mt-1 text-2xl font-extrabold text-[#0F766E]">
            {formatCurrency(totals.billed)}
          </p>
        </div>

        <div className="bg-white border border-[#E2E8F0] rounded-2xl p-4 shadow-2xs">
          <span className="text-[11px] font-bold uppercase tracking-wider text-[#64748B]">
            Total Paid Amount
          </span>
          <p className="mt-1 text-2xl font-extrabold text-[#15803D]">
            {formatCurrency(totals.paid)}
          </p>
        </div>

        <div className="bg-white border border-[#E2E8F0] rounded-2xl p-4 shadow-2xs">
          <span className="text-[11px] font-bold uppercase tracking-wider text-[#64748B]">
            Pending Balance
          </span>
          <p className="mt-1 text-2xl font-extrabold text-[#B45309]">
            {formatCurrency(totals.pending)}
          </p>
        </div>
      </div>

      {/* Filters Toolbar */}
      <div className="bg-white border border-[#E2E8F0] rounded-2xl p-4 shadow-2xs space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="flex flex-wrap items-center gap-1.5">
            <span className="inline-flex items-center gap-1 text-xs font-bold text-[#475569] mr-1">
              <Calendar className="w-3.5 h-3.5 text-[#0F766E]" />
              Date:
            </span>
            {DATE_PRESETS.map((preset) => (
              <button
                key={preset.id}
                type="button"
                onClick={() => setDatePreset(preset.id)}
                className={`px-3 py-1.5 rounded-xl text-xs font-bold transition-colors cursor-pointer border ${
                  datePreset === preset.id
                    ? 'bg-[#0F766E] text-white border-[#0F766E]'
                    : 'bg-[#F8FAFC] text-[#334155] border-[#E2E8F0] hover:border-[#14B8A6]'
                }`}
              >
                {preset.label}
              </button>
            ))}
          </div>

          <div className="flex items-center gap-2">
            <div className="relative">
              <Search className="w-3.5 h-3.5 text-[#64748B] absolute left-3 top-1/2 -translate-y-1/2" />
              <input
                type="text"
                value={searchText}
                onChange={(e) => setSearchText(e.target.value)}
                placeholder="Search order ID, product, seller..."
                className="pl-8 pr-3 py-1.5 text-xs rounded-xl border border-[#CBD5E1] bg-white text-[#0F172A] focus:outline-none focus:border-[#0F766E] w-56"
              />
            </div>

            <button
              type="button"
              onClick={() => onRefreshOrders?.({ force: true })}
              disabled={ordersLoading}
              className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl border border-[#CBD5E1] bg-white hover:bg-[#F5FAF8] text-xs font-bold text-[#0F766E] cursor-pointer disabled:opacity-50"
            >
              <RefreshCw className={`w-3.5 h-3.5 ${ordersLoading ? 'animate-spin' : ''}`} />
              <span>Refresh</span>
            </button>
          </div>
        </div>

        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="flex flex-wrap items-center gap-1.5">
            <span className="text-xs font-bold text-[#475569] mr-1">Payment Status:</span>
            {STATUS_FILTERS.map((st) => (
              <button
                key={st.id}
                type="button"
                onClick={() => setStatusFilter(st.id)}
                className={`px-3 py-1 rounded-full text-xs font-bold transition-colors cursor-pointer border ${
                  statusFilter === st.id
                    ? 'bg-[#CCFBF1] text-[#0F766E] border-[#14B8A6]'
                    : 'bg-white text-[#475569] border-[#E2E8F0] hover:bg-[#F8FAFC]'
                }`}
              >
                {st.label}
              </button>
            ))}
          </div>

          {datePreset === 'custom' && (
            <div className="flex flex-wrap items-center gap-2 text-xs">
              <label className="text-[#475569] font-semibold">From:</label>
              <input
                type="date"
                value={customStart}
                onChange={(e) => setCustomStart(e.target.value)}
                className="rounded-lg border border-[#CBD5E1] px-2.5 py-1 text-xs text-[#0F172A] focus:outline-none focus:border-[#0F766E]"
              />
              <label className="text-[#475569] font-semibold">To:</label>
              <input
                type="date"
                value={customEnd}
                onChange={(e) => setCustomEnd(e.target.value)}
                className="rounded-lg border border-[#CBD5E1] px-2.5 py-1 text-xs text-[#0F172A] focus:outline-none focus:border-[#0F766E]"
              />
            </div>
          )}
        </div>
      </div>

      {/* Bills Table */}
      <div className="bg-white border border-[#E2E8F0] rounded-2xl shadow-2xs overflow-hidden">
        {ordersLoading && filteredOrders.length === 0 ? (
          <div className="py-12 flex items-center justify-center gap-2 text-xs font-semibold text-[#0F766E]">
            <Loader2 className="w-4 h-4 animate-spin" />
            <span>Loading billing history...</span>
          </div>
        ) : filteredOrders.length === 0 ? (
          <div className="py-12 text-center space-y-1.5">
            <FileText className="w-7 h-7 text-[#94A3B8] mx-auto" />
            <p className="text-sm font-bold text-[#0F172A]">No bills found</p>
            <p className="text-xs text-[#64748B]">
              Try adjusting your date preset, payment status filter, or search query.
            </p>
          </div>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-left border-collapse">
              <thead>
                <tr className="bg-[#F5FAF8] border-b border-[#E2E8F0] text-[11px] font-bold uppercase tracking-wider text-[#475569]">
                  <th className="py-3 px-4">Order / Bill ID</th>
                  <th className="py-3 px-4">Date</th>
                  <th className="py-3 px-4">Product / Seller</th>
                  <th className="py-3 px-4 text-right">Total</th>
                  <th className="py-3 px-4 text-right">Paid</th>
                  <th className="py-3 px-4 text-right">Balance</th>
                  <th className="py-3 px-4">Payment Status</th>
                  <th className="py-3 px-4 text-right">Actions</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-[#F1F5F9] text-xs">
                {filteredOrders.map((order) => {
                  const code = order.displayOrderId || order.orderId || order.id;
                  const { total, paid, remaining } = getOrderAmounts(order);
                  const bucket = getNormalizedPaymentBucket(order);
                  const isCancelled = /cancel|reject/i.test(String(order.status || ''));
                  const canPayNow = remaining > 0.01 && !isCancelled;

                  return (
                    <tr key={order.id || code} className="hover:bg-[#F8FAFC] transition-colors">
                      <td className="py-3 px-4 font-bold text-[#0F172A] whitespace-nowrap">
                        {code}
                      </td>
                      <td className="py-3 px-4 text-[#475569] whitespace-nowrap">
                        {formatDate(order.orderDate || order.createdAt || order.purchaseDate)}
                      </td>
                      <td className="py-3 px-4">
                        <p className="font-semibold text-[#0F172A] truncate max-w-[220px]">
                          {order.product || order.productName || 'Produce Order'}
                        </p>
                        <p className="text-[11px] text-[#64748B]">
                          {order.sellerName || 'Seller'} ({order.sellerType || 'Vendor'})
                        </p>
                      </td>
                      <td className="py-3 px-4 text-right font-bold text-[#0F172A] whitespace-nowrap">
                        {formatCurrency(total)}
                      </td>
                      <td className="py-3 px-4 text-right font-semibold text-[#15803D] whitespace-nowrap">
                        {formatCurrency(paid)}
                      </td>
                      <td className="py-3 px-4 text-right font-semibold text-[#B45309] whitespace-nowrap">
                        {formatCurrency(remaining)}
                      </td>
                      <td className="py-3 px-4 whitespace-nowrap">
                        {bucket === 'paid' && (
                          <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-[#DCFCE7] text-[#15803D]">
                            <CheckCircle2 className="w-3 h-3" />
                            Paid
                          </span>
                        )}
                        {bucket === 'partial' && (
                          <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-[#FFEDD5] text-[#C2410C]">
                            <Clock className="w-3 h-3" />
                            Partially Paid
                          </span>
                        )}
                        {bucket === 'pending' && (
                          <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-[11px] font-bold bg-[#FEF3C7] text-[#B45309]">
                            <AlertCircle className="w-3 h-3" />
                            Pending
                          </span>
                        )}
                      </td>
                      <td className="py-3 px-4 text-right whitespace-nowrap">
                        <div className="inline-flex items-center gap-1.5">
                          <button
                            type="button"
                            onClick={() => onViewInvoice?.(order)}
                            className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg border border-[#CBD5E1] bg-white hover:bg-[#F5FAF8] text-[11px] font-bold text-[#0F766E] cursor-pointer"
                          >
                            <FileText className="w-3 h-3" />
                            <span>Invoice</span>
                          </button>
                          <button
                            type="button"
                            onClick={() => handleDownloadPdf(order)}
                            disabled={downloadingId === (order.id || code)}
                            className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg border border-[#CBD5E1] bg-white hover:bg-[#F5FAF8] text-[11px] font-bold text-[#334155] cursor-pointer disabled:opacity-50"
                          >
                            {downloadingId === (order.id || code) ? (
                              <Loader2 className="w-3 h-3 animate-spin" />
                            ) : (
                              <Download className="w-3 h-3" />
                            )}
                            <span>PDF</span>
                          </button>
                          {canPayNow && (
                            <button
                              type="button"
                              onClick={() => setPayModalOrder(order)}
                              className="inline-flex items-center gap-1 px-2.5 py-1 rounded-lg bg-[#0F766E] hover:bg-[#115E59] text-white text-[11px] font-bold cursor-pointer"
                            >
                              <Wallet className="w-3 h-3" />
                              <span>Pay Now</span>
                            </button>
                          )}
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {/* Offscreen Invoice Renderer for Direct PDF Download */}
      {offscreenOrder && (
        <CustomerInvoicePreviewModal
          isOpen
          offscreen
          order={offscreenOrder}
          customerProfile={customerProfile}
          onClose={() => setOffscreenOrder(null)}
        />
      )}

      {/* Pay Remaining Balance Modal */}
      <PayRemainingAmountModal
        isOpen={Boolean(payModalOrder)}
        order={payModalOrder}
        summary={null}
        onClose={() => setPayModalOrder(null)}
        onSubmitPayment={onSubmitPaymentReference}
        onSubmitted={async () => {
          setPayModalOrder(null);
          await onRefreshOrders?.({ force: true });
        }}
      />
    </div>
  );
}
