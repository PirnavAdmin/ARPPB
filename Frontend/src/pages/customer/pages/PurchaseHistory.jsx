import { useState, useMemo, useRef } from 'react';
import dayjs from 'dayjs';
import {
  History,
  Clock,
  CheckCircle2,
  Wallet,
  Eye,
  Calendar,
  MapPin,
  Package,
  Download,
  Loader2,
} from 'lucide-react';
import { useCustomer } from '../context/useCustomer';
import { useDebounce } from '../../../hooks/useDebounce';
import { usePagination } from '../../../hooks/usePagination';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate, isDateInRange } from '../../../utils/formatDate';
import CompactOrderId from '../components/CompactOrderId';
import CustomerPageHeader from '../components/CustomerPageHeader';
import CustomerStatCard from '../components/CustomerStatCard';
import CustomerSearch from '../components/CustomerSearch';
import CustomerOrderTable from '../components/CustomerOrderTable';
import CustomerPagination from '../components/CustomerPagination';
import CustomerStatusBadge from '../components/CustomerStatusBadge';
import CustomerModal from '../components/CustomerModal';
import CustomerInvoicePreviewModal from '../components/CustomerInvoicePreviewModal';
import {
  buildSafeInvoiceFilename,
  enrichOrderWithPaymentsForInvoice,
} from '../utils/customerInvoiceHelper';
import { fetchCustomerOrderById } from '../../../services/customer/customerOrderService';
import { mapBackendOrderToUiOrder } from '../data/customerDtoAdapter';

export function PurchaseHistory() {
  const { purchaseHistory, categories, profile } = useCustomer();

  const [searchQuery, setSearchQuery] = useState('');
  const debouncedSearch = useDebounce(searchQuery, 200);
  const [categoryFilter, setCategoryFilter] = useState('All');
  const [statusFilter, setStatusFilter] = useState('All');
  const [datePreset, setDatePreset] = useState('all');
  const [fromDate, setFromDate] = useState('');
  const [toDate, setToDate] = useState('');
  const [notificationRecord, setNotificationRecord] = useState(
    () => new URLSearchParams(window.location.search).get('notificationRecord')
  );

  const [selectedTxn, setSelectedTxn] = useState(null);
  const [downloadingPdfOrder, setDownloadingPdfOrder] = useState(null);
  const [isDownloadingInvoice, setIsDownloadingInvoice] = useState(false);
  const purchaseHistoryTableRef = useRef(null);

  const handleDownloadPurchaseInvoice = async (txn) => {
    const orderCode = txn?.orderId || txn?.saleId || txn?.id;
    if (!orderCode || isDownloadingInvoice) return;
    setIsDownloadingInvoice(true);
    try {
      let invoiceOrder = {
        id: txn.orderId || txn.id,
        orderId: txn.orderId || String(txn.id),
        displayOrderId: txn.displayOrderId || null,
        transactionId: txn.transactionId || '',
        orderDate: txn.purchaseDate || '',
        orderStatus: txn.status || '',
        product: txn.productName || '',
        category: txn.category || '',
        sellerName: txn.sellerName || '',
        sellerCategory: txn.sellerCategory || '',
        batchReference: txn.batchReference || '',
        quantity: txn.quantity ?? 1,
        unitPrice: txn.unitPrice ?? 0,
        totalAmount: txn.totalAmount ?? 0,
        expectedPaymentDate: txn.expectedPaymentDate || '',
      };
      try {
        const dto = await fetchCustomerOrderById(txn.orderId || orderCode);
        if (dto) {
          invoiceOrder = { ...invoiceOrder, ...mapBackendOrderToUiOrder(dto) };
        }
      } catch {
        // Keep available purchase history fields without inventing missing payment data
      }
      invoiceOrder = await enrichOrderWithPaymentsForInvoice(invoiceOrder);
      setDownloadingPdfOrder(invoiceOrder);
      await new Promise((resolve) => {
        requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(resolve, 120)));
      });
      const el = document.getElementById('arppb-invoice-offscreen-body');
      const { exportInvoiceElementToPdf } = await import('../utils/customerInvoicePdf');
      await exportInvoiceElementToPdf(
        el,
        buildSafeInvoiceFilename(invoiceOrder.displayOrderId || invoiceOrder.orderId || orderCode)
      );
    } catch (err) {
      console.error('Failed to download invoice:', err);
    } finally {
      setDownloadingPdfOrder(null);
      setIsDownloadingInvoice(false);
    }
  };

  const filteredHistory = useMemo(() => {
    const q = debouncedSearch.trim().toLowerCase();
    return purchaseHistory.filter((item) => {
      if (
        notificationRecord &&
        ![item.id, item.orderId, item.saleId, item.transactionId, item.displayOrderId]
          .some((value) => String(value || '').toLowerCase() === notificationRecord.toLowerCase())
      ) return false;
      if (categoryFilter !== 'All' && item.category !== categoryFilter) return false;
      if (statusFilter !== 'All' && item.status !== statusFilter) return false;

      if (fromDate || toDate) {
        if (!isDateInRange(item.purchaseDate, 'custom', fromDate, toDate, dayjs().format('YYYY-MM-DD'))) {
          return false;
        }
      } else if (
        datePreset !== 'all' &&
        !isDateInRange(item.purchaseDate, datePreset, '', '', dayjs().format('YYYY-MM-DD'))
      ) {
        return false;
      }

      if (q) {
        const hit = [
          item.displayOrderId,
          item.transactionId,
          item.orderId,
          item.productName,
          item.category,
          item.location,
          item.batchReference,
        ]
          .filter(Boolean)
          .some((v) => String(v).toLowerCase().includes(q));
        if (!hit) return false;
      }
      return true;
    });
  }, [purchaseHistory, debouncedSearch, categoryFilter, statusFilter, datePreset, fromDate, toDate, notificationRecord]);

  const summary = useMemo(() => {
    const totalCount = purchaseHistory.length;
    const completedCount = purchaseHistory.filter((p) => p.status === 'Completed').length;
    const confirmedCount = purchaseHistory.filter((p) => p.status === 'Confirmed').length;
    const totalValue = purchaseHistory.reduce(
      (sum, p) => sum + (Number(p.totalAmount) || 0),
      0
    );
    return { totalCount, completedCount, confirmedCount, totalValue };
  }, [purchaseHistory]);

  const pagination = usePagination(filteredHistory, 8);

  const handleResetFilters = () => {
    setSearchQuery('');
    setCategoryFilter('All');
    setStatusFilter('All');
    setDatePreset('all');
    setFromDate('');
    setToDate('');
    setNotificationRecord(null);
    pagination.goToPage(1);
  };

  const focusPurchaseHistory = (nextStatus = 'All') => {
    setSearchQuery('');
    setCategoryFilter('All');
    setStatusFilter(nextStatus);
    setDatePreset('all');
    setFromDate('');
    setToDate('');
    pagination.goToPage(1);
    purchaseHistoryTableRef.current?.scrollIntoView({ behavior: 'smooth', block: 'start' });
  };

  const filterConfig = [
    {
      key: 'category',
      label: 'Product Category',
      value: categoryFilter,
      onChange: (val) => {
        setCategoryFilter(val);
        pagination.goToPage(1);
      },
      options: [
        { label: 'All Categories', value: 'All' },
        ...categories.map((c) => ({ label: c.name, value: c.name })),
      ],
    },
    {
      key: 'status',
      label: 'Purchase Status',
      value: statusFilter,
      onChange: (val) => {
        setStatusFilter(val);
        pagination.goToPage(1);
      },
      options: [
        { label: 'All Status', value: 'All' },
        { label: 'Completed', value: 'Completed' },
        { label: 'Confirmed', value: 'Confirmed' },
      ],
    },
    {
      key: 'datePreset',
      label: 'Date Range',
      value: datePreset,
      onChange: (val) => {
        setDatePreset(val);
        if (val !== 'custom') {
          setFromDate('');
          setToDate('');
        }
        pagination.goToPage(1);
      },
      options: [
        { label: 'All Time', value: 'all' },
        { label: 'Last 7 Days', value: 'last7' },
        { label: 'Last 30 Days', value: 'last30' },
        { label: 'This Month', value: 'thisMonth' },
        { label: 'Last Month', value: 'lastMonth' },
        { label: 'Custom Range', value: 'custom' },
      ],
    },
  ];

  const columns = [
    {
      key: 'displayOrderId',
      label: 'Order ID',
      sortable: true,
      sortAccessor: (row) => {
        const match = String(row.displayOrderId || '').match(/(\d+)$/);
        return match ? Number(match[1]) : Number.MAX_SAFE_INTEGER;
      },
      render: (row) => (
        <div>
          <CompactOrderId
            value={row.displayOrderId || '—'}
            showCopy={Boolean(row.displayOrderId)}
            className="font-bold text-[#0F766E]"
          />
        </div>
      ),
    },
    {
      key: 'purchaseDate',
      label: 'Purchase Date',
      sortable: true,
      render: (row) => <span className="text-xs">{formatDate(row.purchaseDate)}</span>,
    },
    {
      key: 'productName',
      label: 'Product Name',
      sortable: true,
      render: (row) => (
        <div>
          <span className="font-semibold text-[#0F172A] block">{row.productName}</span>
          <span className="text-[11px] text-[#64748B]">{row.category}</span>
        </div>
      ),
    },
    {
      key: 'quantity',
      label: 'Quantity',
      render: (row) => <span className="font-semibold">{row.quantity}</span>,
    },
    {
      key: 'unitPrice',
      label: 'Unit Price',
      align: 'right',
      sortable: true,
      render: (row) => <span>{formatCurrency(row.unitPrice)}</span>,
    },
    {
      key: 'totalAmount',
      label: 'Total Amount',
      align: 'center',
      sortable: true,
      render: (row) => (
        <span className="font-bold text-[#0F766E]">
          {formatCurrency(row.totalAmount)}
        </span>
      ),
    },
    {
      key: 'expectedPaymentDate',
      label: 'Expected Payment Date',
      render: (row) => (
        <span className="text-xs">{formatDate(row.expectedPaymentDate)}</span>
      ),
    },
    {
      key: 'status',
      label: 'Status',
      render: (row) => <CustomerStatusBadge status={row.status} size="xs" />,
    },
    {
      key: 'actions',
      label: 'Action',
      align: 'right',
      render: (row) => (
        <button
          type="button"
          onClick={() => setSelectedTxn(row)}
          className="h-8 inline-flex items-center gap-1.5 px-2.5 text-xs font-semibold rounded-lg bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
        >
          <Eye className="w-3.5 h-3.5" />
          <span>Details</span>
        </button>
      ),
    },
  ];

  const hasExtraFilter = Boolean(searchQuery.trim() || fromDate || toDate || datePreset !== 'all');

  return (
    <div className="space-y-4">
      <CustomerPageHeader
        title="Purchase History"
        subtitle="Audit log of completed and OTP-confirmed raw agricultural product purchases."
        icon={History}
        badge={`${purchaseHistory.length} Transactions`}
      />

      {/* KPI Cards */}
      <section
        className="grid gap-3"
        style={{ gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 15rem), 1fr))' }}
      >
        <CustomerStatCard
          title="Confirmed Purchases"
          value={summary.totalCount}
          description="Confirmed & completed records"
          icon={Package}
          onClick={() => focusPurchaseHistory()}
        />
        <CustomerStatCard
          title="In Fulfilment (Confirmed)"
          value={summary.confirmedCount}
          description="OTP verified, preparing delivery"
          icon={Clock}
          onClick={() => focusPurchaseHistory('Confirmed')}
        />
        <CustomerStatCard
          title="Completed Orders"
          value={summary.completedCount}
          description="Delivered & finalized"
          icon={CheckCircle2}
          onClick={() => focusPurchaseHistory('Completed')}
        />
        <CustomerStatCard
          title="Total Purchase Spend"
          value={formatCurrency(summary.totalValue, false)}
          description="Cumulative verified purchase value"
          icon={Wallet}
          onClick={() => focusPurchaseHistory()}
        />
      </section>

      {/* Compact Single-Row Search, Filters & Date Range Toolbar */}
      <div className="bg-white border border-[#E2E8F0] rounded-xl p-2.5 flex flex-wrap items-center justify-between gap-2 shadow-xs">
        <div className="flex flex-wrap items-center gap-2 flex-1 min-w-0">
          <div className="flex-1 min-w-[160px] max-w-xs">
            <CustomerSearch
              value={searchQuery}
              onChange={(val) => {
                setSearchQuery(val);
                pagination.goToPage(1);
              }}
              placeholder="Search purchases..."
            />
          </div>
          {filterConfig.map((f) => {
            const widthClass =
              f.key === 'category'
                ? 'w-[145px]'
                : f.key === 'status'
                ? 'w-[115px]'
                : 'w-[105px]';
            return (
              <select
                key={f.key}
                aria-label={f.label}
                value={f.value}
                onChange={(e) => f.onChange(e.target.value)}
                className={`h-9 ${widthClass} shrink-0 px-2.5 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-lg text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] cursor-pointer`}
              >
                {f.options.map((opt) => (
                  <option key={opt.value} value={opt.value}>
                    {opt.label}
                  </option>
                ))}
              </select>
            );
          })}
          <div className="flex flex-wrap sm:flex-nowrap items-center gap-1.5 shrink-0">
            <Calendar className="w-3.5 h-3.5 text-[#0F766E] shrink-0" />
            <input
              type="date"
              aria-label="Purchase history start date"
              value={fromDate}
              onChange={(e) => {
                setFromDate(e.target.value);
                setDatePreset('custom');
                pagination.goToPage(1);
              }}
              className="h-9 w-[142px] px-2 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-lg text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E]"
            />
            <span className="text-xs text-[#64748B]">–</span>
            <input
              type="date"
              aria-label="Purchase history end date"
              value={toDate}
              onChange={(e) => {
                setToDate(e.target.value);
                setDatePreset('custom');
                pagination.goToPage(1);
              }}
              className="h-9 w-[142px] px-2 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-lg text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E]"
            />
          </div>
          {hasExtraFilter && (
            <button
              type="button"
              onClick={handleResetFilters}
              className="h-9 px-2.5 text-xs font-semibold rounded-lg border border-[#E2E8F0] bg-white text-[#64748B] hover:text-[#0F172A] cursor-pointer whitespace-nowrap shrink-0"
            >
              Reset
            </button>
          )}
        </div>
        <div className="text-xs font-semibold text-[#64748B] whitespace-nowrap shrink-0">
          <strong className="text-[#0F172A]">{filteredHistory.length}</strong> Records
        </div>
      </div>

      {/* Purchase History Table */}
      <div ref={purchaseHistoryTableRef} className="bg-white border border-[#E2E8F0] rounded-xl overflow-hidden shadow-xs">
        <CustomerOrderTable
          columns={columns}
          data={pagination.paginatedData}
          rowKey="transactionId"
          enablePagination={false}
          emptyTitle="No Purchase History Records Match"
          emptyDescription="Try clearing your date range or category filters to view completed and confirmed purchases."
          emptyIcon={History}
          onResetFilters={handleResetFilters}
        />
        <CustomerPagination {...pagination} pageSizeOptions={[5, 8, 15, 25]} />
      </div>

      {/* Transaction Details Modal */}
      <CustomerModal
        isOpen={Boolean(selectedTxn)}
        onClose={() => setSelectedTxn(null)}
        title={`Purchase Transaction Details – ${selectedTxn?.displayOrderId || ''}`}
        subtitle={
          selectedTxn
            ? `Linked Order: ${selectedTxn.displayOrderId || '—'} • Lot ${selectedTxn.batchReference || 'Standard'}`
            : ''
        }
        size="md"
        footer={
          <div className="flex flex-wrap items-center justify-between w-full gap-2">
            <button
              type="button"
              onClick={() => handleDownloadPurchaseInvoice(selectedTxn)}
              disabled={!selectedTxn || isDownloadingInvoice}
              className="h-9 inline-flex items-center gap-1.5 px-3.5 text-xs font-bold rounded-xl bg-[#094C3D] text-white hover:bg-[#0D5E4C] disabled:opacity-60 transition-colors cursor-pointer"
            >
              {isDownloadingInvoice ? (
                <Loader2 className="w-3.5 h-3.5 animate-spin" />
              ) : (
                <Download className="w-3.5 h-3.5" />
              )}
              <span>{isDownloadingInvoice ? 'Generating PDF...' : 'Download Invoice'}</span>
            </button>
            <button
              type="button"
              onClick={() => setSelectedTxn(null)}
              className="px-4 py-2 text-xs font-semibold rounded-xl border border-[#E2E8F0] bg-white text-[#0F172A] hover:bg-[#F8FAFC] cursor-pointer"
            >
              Close
            </button>
          </div>
        }
      >
        {selectedTxn && (
          <div className="space-y-4 text-xs">
            <div className="p-4 rounded-xl bg-[#F8FAFC] border border-[#E2E8F0] grid grid-cols-2 gap-3">
              <div>
                <span className="text-[#64748B] block">Order ID</span>
                <CompactOrderId
                  value={selectedTxn.displayOrderId || '—'}
                  showCopy={Boolean(selectedTxn.displayOrderId)}
                  className="font-bold text-[#0F766E]"
                />
              </div>
              <div>
                <span className="text-[#64748B] block">Status</span>
                <div className="mt-0.5">
                  <CustomerStatusBadge status={selectedTxn.status} size="xs" />
                </div>
              </div>
              <div>
                <span className="text-[#64748B] block">Purchase Date</span>
                <span className="font-semibold text-[#0F172A]">
                  {formatDate(selectedTxn.purchaseDate)}
                </span>
              </div>
              <div>
                <span className="text-[#64748B] block">Expected Payment Date</span>
                <span className="font-semibold text-[#0F766E]">
                  {formatDate(selectedTxn.expectedPaymentDate)}
                </span>
              </div>
            </div>

            <div className="p-4 rounded-xl border border-[#E2E8F0] space-y-2.5">
              <h4 className="font-bold text-[#0F172A] flex items-center gap-1.5">
                <Package className="w-4 h-4 text-[#0F766E]" />
                Product &amp; Transaction Breakdown
              </h4>
              <div className="flex justify-between">
                <span className="text-[#64748B]">Product Name</span>
                <span className="font-bold text-[#0F172A]">{selectedTxn.productName}</span>
              </div>
              <div className="flex justify-between">
                <span className="text-[#64748B]">Category</span>
                <span className="font-semibold text-[#0F172A]">{selectedTxn.category}</span>
              </div>
              <div className="flex justify-between items-center">
                <span className="text-[#64748B] inline-flex items-center gap-1">
                  <MapPin className="w-3.5 h-3.5 text-[#0F766E]" /> Source Region
                </span>
                <span className="font-medium text-[#0F172A]">{selectedTxn.location}</span>
              </div>
              <div className="flex justify-between">
                <span className="text-[#64748B]">Quantity</span>
                <span className="font-semibold">{selectedTxn.quantity}</span>
              </div>
              <div className="flex justify-between">
                <span className="text-[#64748B]">Unit Price</span>
                <span className="font-semibold">{formatCurrency(selectedTxn.unitPrice)}</span>
              </div>
              <div className="pt-2 border-t border-[#E2E8F0] flex justify-between text-sm font-extrabold text-[#0F766E]">
                <span>Total Amount</span>
                <span>{formatCurrency(selectedTxn.totalAmount)}</span>
              </div>
            </div>
          </div>
        )}
      </CustomerModal>

      {downloadingPdfOrder && (
        <CustomerInvoicePreviewModal
          isOpen={true}
          order={downloadingPdfOrder}
          customerProfile={profile}
          offscreen={true}
        />
      )}
    </div>
  );
}

export default PurchaseHistory;
