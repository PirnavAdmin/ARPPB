import { useState, useMemo, useEffect, useRef } from 'react';
import dayjs from 'dayjs';
import {
  Truck,
  Package,
  Clock,
  CheckCircle2,
  XCircle,
  Eye,
  AlertCircle,
  RefreshCw,
  Loader2,
  Download,
} from 'lucide-react';
import api from '../../../API/Config';
import { useCustomer } from '../context/useCustomer';
import { CUSTOMER_ORDER_STATUSES } from '../data/customerData';
import { useDebounce } from '../../../hooks/useDebounce';
import { usePagination } from '../../../hooks/usePagination';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate, isDateInRange } from '../../../utils/formatDate';
import CustomerPageHeader from '../components/CustomerPageHeader';
import CustomerStatCard from '../components/CustomerStatCard';
import CustomerSearch from '../components/CustomerSearch';
import CustomerFilters from '../components/CustomerFilters';
import CustomerOrderTable from '../components/CustomerOrderTable';
import CompactOrderId from '../components/CompactOrderId';
import CustomerPagination from '../components/CustomerPagination';
import CustomerStatusBadge from '../components/CustomerStatusBadge';
import CustomerOrderDetailsModal from '../components/CustomerOrderDetailsModal';
import CustomerInvoicePreviewModal, { exportInvoiceElementToPdf } from '../components/CustomerInvoicePreviewModal';
import { fetchCustomerOrderById } from '../../../services/customer/customerOrderService';
import { mapBackendOrderToUiOrder } from '../data/customerDtoAdapter';
import CentralizedTransactionsPanel from '../../../components/shared/transactions/CentralizedTransactionsPanel';

export function MyOrders() {
  const {
    orders,
    categories,
    ordersLoading,
    ordersError,
    loadOrders,
    profile,
  } = useCustomer();

  const [activeTab, setActiveTab] = useState('All Orders');
  const [searchQuery, setSearchQuery] = useState('');
  const debouncedSearch = useDebounce(searchQuery, 200);
  const [categoryFilter, setCategoryFilter] = useState('All');
  const [datePreset, setDatePreset] = useState('all');
  const [notificationRecord, setNotificationRecord] = useState(
    () => new URLSearchParams(window.location.search).get('notificationRecord')
  );

  const [selectedOrderId, setSelectedOrderId] = useState(null);
  const [downloadingInvoiceId, setDownloadingInvoiceId] = useState(null);
  const [isDownloadingBulk, setIsDownloadingBulk] = useState(false);
  const [viewMode, setViewMode] = useState('orders'); // 'orders' | 'centralized'
  const [invoicePreviewOrder, setInvoicePreviewOrder] = useState(null);
  const [downloadingPdfOrder, setDownloadingPdfOrder] = useState(null);

  const handleDownloadInvoice = async (row) => {
    const orderCode = row?.orderId || row?.id;
    if (!orderCode || downloadingInvoiceId) return;
    setDownloadingInvoiceId(row.id);
    try {
      const isModalOpenForRow = invoicePreviewOrder?.id === row.id;
      if (!isModalOpenForRow) {
        setDownloadingPdfOrder(row);
        await new Promise((resolve) => setTimeout(resolve, 200));
      }
      const el = document.getElementById('arppb-invoice-body');
      await exportInvoiceElementToPdf(el, `ARPPB_Invoice_${orderCode}.pdf`);
    } catch (err) {
      console.error('Failed to download invoice:', err);
    } finally {
      setDownloadingPdfOrder(null);
      setDownloadingInvoiceId(null);
    }
  };

  const handleDownloadAllInvoices = async () => {
    if (isDownloadingBulk) return;
    if (eligibleOrders.length === 0) {
      return;
    }
    setIsDownloadingBulk(true);
    try {
      const orderIds = eligibleOrders.map((o) => o.orderId || o.id).join(',');
      const response = await api.get('/api/v1/customer/orders/invoices/bulk', {
        params: { orderIds },
        responseType: 'blob',
      });
      const blob = new Blob([response.data], { type: 'application/zip' });
      const url = window.URL.createObjectURL(blob);
      const link = document.createElement('a');
      link.href = url;
      link.download = `AgriConnect_Invoices_${new Date().toISOString().slice(0, 10).replace(/-/g, '')}.zip`;
      document.body.appendChild(link);
      link.click();
      link.remove();
      window.URL.revokeObjectURL(url);
    } catch (err) {
      console.error('Failed to download invoices:', err);
    } finally {
      setIsDownloadingBulk(false);
    }
  };
  const [selectedOrderDetail, setSelectedOrderDetail] = useState(null);
  const detailReqRef = useRef(0);

  // Always fetch latest backend order statuses when opening My Orders
  useEffect(() => {
    if (typeof loadOrders === 'function') {
      loadOrders({ force: true });
    }
  }, [loadOrders]);

  const selectedOrderFromList = useMemo(
    () => orders.find((o) => o.id === selectedOrderId) || null,
    [orders, selectedOrderId]
  );

  // Fetch authoritative order details (status, timeline, cancellationReason) from GET /api/v1/customer/orders/{id}
  useEffect(() => {
    if (!selectedOrderId) {
      setSelectedOrderDetail(null);
      return;
    }
    const reqId = ++detailReqRef.current;
    setSelectedOrderDetail(null);
    fetchCustomerOrderById(selectedOrderId)
      .then((dto) => {
        if (detailReqRef.current === reqId && dto) {
          setSelectedOrderDetail(mapBackendOrderToUiOrder(dto));
        }
      })
      .catch(() => {
        // Fall back to the list item if details endpoint fails
      });
  }, [selectedOrderId]);

  const selectedOrder = selectedOrderDetail || selectedOrderFromList;

  const tabCounts = useMemo(() => {
    const counts = { 'All Orders': orders.length };
    CUSTOMER_ORDER_STATUSES.slice(1).forEach((st) => {
      counts[st] = orders.filter((o) => o.orderStatus === st).length;
    });
    return counts;
  }, [orders]);

  const filteredOrders = useMemo(() => {
    const q = debouncedSearch.trim().toLowerCase();
    return orders.filter((o) => {
      if (notificationRecord && ![o.id, o.orderId, o.transactionId].some((value) => String(value || '').toLowerCase() === notificationRecord.toLowerCase())) return false;
      if (activeTab !== 'All Orders' && o.orderStatus !== activeTab) {
        return false;
      }
      if (categoryFilter !== 'All' && o.category !== categoryFilter) {
        return false;
      }
      if (
        datePreset !== 'all' &&
        !isDateInRange(o.orderDate, datePreset, '', '', dayjs().format('YYYY-MM-DD'))
      ) {
        return false;
      }
      if (q) {
        const hit = [o.id, o.transactionId, o.product, o.category, o.sellerName, o.sellerType, o.batchReference]
          .filter(Boolean)
          .some((v) => String(v).toLowerCase().includes(q));
        if (!hit) return false;
      }
      return true;
    });
  }, [orders, activeTab, categoryFilter, datePreset, debouncedSearch, notificationRecord]);

  const pagination = usePagination(filteredOrders, 8);

  const eligibleOrders = useMemo(
    () =>
      filteredOrders.filter(
        (o) => !['Cancelled', 'Rejected'].includes(o.orderStatus)
      ),
    [filteredOrders]
  );

  const handleResetFilters = () => {
    setActiveTab('All Orders');
    setSearchQuery('');
    setCategoryFilter('All');
    setDatePreset('all');
    setNotificationRecord(null);
    pagination.goToPage(1);
  };

  const handleOrderSummaryClick = (status) => {
    setViewMode('orders');
    setActiveTab(status);
    setSearchQuery('');
    setCategoryFilter('All');
    setDatePreset('all');
    setNotificationRecord(null);
    pagination.goToPage(1);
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
      key: 'datePreset',
      label: 'Order Date',
      value: datePreset,
      onChange: (val) => {
        setDatePreset(val);
        pagination.goToPage(1);
      },
      options: [
        { label: 'All Time', value: 'all' },
        { label: 'Today', value: 'today' },
        { label: 'Yesterday', value: 'yesterday' },
        { label: 'Last 7 Days', value: 'last7' },
        { label: 'Last 30 Days', value: 'last30' },
      ],
    },
  ];

  const columns = [
    {
      key: 'id',
      label: 'Order ID',
      align: 'left',
      widthClass: 'w-[11%]',
      sortable: true,
      render: (row) => (
        <div className="min-w-0 leading-tight">
          <CompactOrderId
            value={row.displayOrderId || row.id}
            className="font-bold text-[#0F766E]"
          />
        </div>
      ),
    },
    {
      key: 'orderDate',
      label: 'Order Date',
      align: 'center',
      widthClass: 'w-[9%]',
      sortable: true,
      render: (row) => <span className="text-xs whitespace-nowrap">{formatDate(row.orderDate)}</span>,
    },
    {
      key: 'product',
      label: 'Product & Seller',
      widthClass: 'w-[23%]',
      sortable: true,
      render: (row) => {
        const sellerType =
          row.sellerType && row.sellerType !== 'Vendor'
            ? row.sellerType
            : String(row.id || '').startsWith('FS-')
            ? 'Farmer'
            : 'Vendor';
        return (
          <div className="leading-tight">
            <span className="font-semibold text-[#0F172A] block truncate" title={row.product}>{row.product}</span>
            <div className="flex flex-wrap items-center gap-1 text-[11px] text-[#64748B] mt-0.5">
              <span className="truncate max-w-[120px]" title={row.sellerName || 'Verified Seller'}>{row.sellerName || 'Verified Seller'}</span>
              <span
                className={`px-1.5 py-0 rounded-full text-[10px] font-bold leading-4 ${
                  sellerType === 'Farmer'
                    ? 'bg-emerald-50 text-emerald-700 border border-emerald-200'
                    : 'bg-[#CCFBF1] text-[#0F766E]'
                }`}
              >
                {sellerType}
              </span>
            </div>
          </div>
        );
      },
    },
    {
      key: 'quantity',
      label: 'Quantity',
      align: 'center',
      widthClass: 'w-[9%]',
      render: (row) => (
        <span className="font-semibold whitespace-nowrap">
          {row.quantity} {row.unit}
        </span>
      ),
    },
    {
      key: 'totalAmount',
      label: 'Total Amount',
      align: 'center',
      widthClass: 'w-[10%]',
      sortable: true,
      render: (row) => (
        <span className="font-bold text-[#0F766E] whitespace-nowrap">
          {formatCurrency(row.totalAmount)}
        </span>
      ),
    },
    {
      key: 'orderStatus',
      label: 'Order & OTP Status',
      align: 'center',
      widthClass: 'w-[12%]',
      render: (row) => (
        <div className="flex flex-col items-center gap-1">
          <CustomerStatusBadge status={row.orderStatus} size="xs" />
          {row.otpStatus && (
            <span className="text-[10px] font-semibold text-[#64748B]">
              OTP: <strong className="text-[#0F766E]">{row.otpStatus}</strong>
            </span>
          )}
        </div>
      ),
    },
    {
      key: 'expectedDeliveryDate',
      label: 'Expected Delivery Date',
      align: 'center',
      widthClass: 'w-[9%]',
      render: (row) => (
        <span className="text-xs whitespace-nowrap">{formatDate(row.expectedDeliveryDate)}</span>
      ),
    },
    {
      key: 'expectedPaymentDate',
      label: 'Expected Payment Date',
      align: 'center',
      widthClass: 'w-[9%]',
      render: (row) => (
        <span className="text-xs whitespace-nowrap">{formatDate(row.expectedPaymentDate)}</span>
      ),
    },
    {
      key: 'actions',
      label: 'Action',
      align: 'center',
      widthClass: 'w-[8%]',
      render: (row) => {
        return (
          <div className="flex flex-col items-center gap-1">
            <button
              type="button"
              onClick={() => setSelectedOrderId(row.id)}
              className="w-full max-w-[120px] h-7 inline-flex items-center justify-center gap-1 px-2 text-[11px] font-semibold rounded-lg bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer"
            >
              <Eye className="w-3 h-3" />
              <span>Details</span>
            </button>
          </div>
        );
      },
    },
  ];

  return (
    <div className="space-y-2.5 sm:space-y-3">
      <CustomerPageHeader
        title="My Orders"
        showBreadcrumb={false}
        icon={Truck}
        badge={`${orders.length} Total Orders`}
      />

      {/* View Switcher: Orders vs Centralized All-Portal Transactions */}
      <div className="flex flex-wrap items-center gap-2">
        <button
          type="button"
          onClick={() => setViewMode('orders')}
          className={`px-3.5 py-2 rounded-xl text-xs font-bold transition-colors cursor-pointer ${
            viewMode === 'orders'
              ? 'bg-[#0F766E] text-white shadow-xs'
              : 'bg-white text-[#475569] border border-[#E2E8F0] hover:bg-slate-50'
          }`}
        >
          My Orders List
        </button>
        <button
          type="button"
          onClick={() => setViewMode('centralized')}
          className={`px-3.5 py-2 rounded-xl text-xs font-bold transition-colors cursor-pointer ${
            viewMode === 'centralized'
              ? 'bg-[#0F766E] text-white shadow-xs'
              : 'bg-white text-[#475569] border border-[#E2E8F0] hover:bg-slate-50'
          }`}
        >
          Centralized Sync View (In &amp; Out)
        </button>
      </div>

      {viewMode === 'centralized' ? (
        <CentralizedTransactionsPanel portal="Customer" interactiveSummaryCards />
      ) : (
        <>

      {ordersError && (
        <div className="p-4 rounded-xl bg-[#FEE2E2] border border-[#DC2626]/20 text-xs text-[#DC2626] flex flex-col sm:flex-row sm:items-center justify-between gap-2">
          <span className="inline-flex items-center gap-2 font-semibold">
            <AlertCircle className="w-4 h-4 shrink-0" />
            {ordersError}
          </span>
          <button
            type="button"
            onClick={() => loadOrders({ force: true })}
            className="inline-flex items-center gap-1 px-3 py-1 rounded-lg bg-white border border-[#DC2626]/30 font-bold hover:bg-red-50 cursor-pointer"
          >
            <RefreshCw className="w-3.5 h-3.5" />
            Retry
          </button>
        </div>
      )}

      {ordersLoading && (
        <div className="p-4 rounded-xl bg-white border border-[#E2E8F0] text-xs text-[#64748B] flex items-center gap-2">
          <Loader2 className="w-4 h-4 animate-spin text-[#0F766E]" />
          <span>Refreshing orders...</span>
        </div>
      )}

      {/* Quick Order Summary Cards */}
      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-5 gap-3">
        <CustomerStatCard
          title="All Orders"
          value={tabCounts['All Orders'] || 0}
          description="All orders placed"
          icon={Package}
          onClick={() => handleOrderSummaryClick('All Orders')}
        />
        <CustomerStatCard
          title="Processing"
          value={tabCounts.Processing || 0}
          description="Orders being processed"
          icon={Clock}
          onClick={() => handleOrderSummaryClick('Processing')}
        />
        <CustomerStatCard
          title="Completed Orders"
          value={tabCounts.Completed || 0}
          description="Delivered & finalized"
          icon={CheckCircle2}
          onClick={() => handleOrderSummaryClick('Completed')}
        />
        <CustomerStatCard
          title="Cancelled Orders"
          value={tabCounts.Cancelled || 0}
          description="Cancelled orders"
          icon={XCircle}
          onClick={() => handleOrderSummaryClick('Cancelled')}
        />
      </div>

      {/* 9 Order Status Tabs */}
      <div className="bg-white border border-[#E2E8F0] rounded-xl p-1.5 flex flex-nowrap justify-start items-center gap-1.5 overflow-x-auto shadow-xs">
        {CUSTOMER_ORDER_STATUSES.map((tab) => {
          const active = activeTab === tab;
          return (
            <button
              key={tab}
              type="button"
              onClick={() => {
                setActiveTab(tab);
                pagination.goToPage(1);
              }}
              className={`inline-flex items-center gap-2 px-3 py-2 rounded-lg text-sm font-bold whitespace-nowrap shrink-0 transition-colors cursor-pointer ${
                active
                  ? 'bg-[#0F766E] text-white shadow-xs'
                  : 'text-[#475569] hover:bg-[#CCFBF1]/70 hover:text-[#0F766E]'
              }`}
            >
              <span>{tab}</span>
              <span
                className={`px-2 py-1 rounded-full text-xs font-extrabold leading-none tabular-nums ${
                  active ? 'bg-white/20 text-white' : 'bg-[#F8FAFC] text-[#0F172A]'
                }`}
              >
                {tabCounts[tab] || 0}
              </span>
            </button>
          );
        })}
      </div>

      {/* Compact Single-Row Search & Filter Toolbar */}
      <div className="bg-white border border-[#E2E8F0] rounded-xl p-2.5 flex flex-wrap lg:flex-nowrap items-center justify-between gap-2 shadow-xs">
        <div className="flex flex-wrap sm:flex-nowrap items-center gap-2 flex-1 min-w-0">
          <div className="w-full sm:w-64 lg:w-72">
            <CustomerSearch
              value={searchQuery}
              onChange={(val) => {
                setSearchQuery(val);
                pagination.goToPage(1);
              }}
              placeholder="Search orders..."
              className="[&_input]:h-9 [&_input]:py-0"
            />
          </div>
          {filterConfig.map((f) => (
            <select
              key={f.key}
              aria-label={f.label}
              value={f.value}
              onChange={(e) => f.onChange(e.target.value)}
              className="h-9 px-2.5 text-xs bg-[#F8FAFC] border border-[#E2E8F0] rounded-lg text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] cursor-pointer"
            >
              {f.options.map((opt) => (
                <option key={opt.value} value={opt.value}>
                  {opt.label}
                </option>
              ))}
            </select>
          ))}
          <button
            type="button"
            onClick={handleDownloadAllInvoices}
            disabled={isDownloadingBulk || eligibleOrders.length === 0}
            className="h-9 inline-flex items-center gap-1.5 px-3 text-xs font-bold rounded-lg bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 disabled:cursor-not-allowed transition-colors cursor-pointer whitespace-nowrap shadow-xs"
          >
            {isDownloadingBulk ? (
              <Loader2 className="w-3.5 h-3.5 animate-spin" />
            ) : (
              <Download className="w-3.5 h-3.5" />
            )}
            <span>{isDownloadingBulk ? 'Downloading...' : 'Download All Invoices'}</span>
          </button>
          {(searchQuery.trim() || activeTab !== 'All Orders' || categoryFilter !== 'All' || datePreset !== 'all') && (
            <button
              type="button"
              onClick={handleResetFilters}
              className="h-9 px-2.5 text-xs font-semibold rounded-lg border border-[#E2E8F0] bg-white text-[#64748B] hover:text-[#0F172A] cursor-pointer whitespace-nowrap"
            >
              Reset
            </button>
          )}
        </div>
        <div className="text-xs font-semibold text-[#64748B] whitespace-nowrap shrink-0">
          <strong className="text-[#0F172A]">{filteredOrders.length}</strong> Orders
        </div>
      </div>

      {/* Orders Table */}
      <div className="bg-white border border-[#E2E8F0] rounded-xl overflow-hidden shadow-xs">
        <CustomerOrderTable
          columns={columns}
          data={pagination.paginatedData}
          rowKey="id"
          tableClassName="table-fixed min-w-[1000px] [&_th]:px-2 [&_th]:py-1.5 [&_th]:text-[10px] [&_td]:px-2 [&_td]:py-1.5 [&_td:nth-child(-n+2)]:px-1.5 [&_tbody_tr:hover]:bg-[#F8FAFC]"
          enablePagination={false}
          emptyTitle={`No ${activeTab === 'All Orders' ? '' : activeTab} Orders Found`}
          emptyDescription="Select a different status tab or clear your active filters."
          emptyIcon={Truck}
          onResetFilters={handleResetFilters}
        />
        <CustomerPagination {...pagination} pageSizeOptions={[5, 8, 15, 25]} />
      </div>
        </>
      )}

      <CustomerOrderDetailsModal
        order={selectedOrder}
        isOpen={Boolean(selectedOrder)}
        onClose={() => setSelectedOrderId(null)}
        onViewInvoice={(order) => setInvoicePreviewOrder(order)}
        onDownloadInvoice={handleDownloadInvoice}
        isDownloadingInvoice={downloadingInvoiceId === selectedOrder?.id}
      />
      <CustomerInvoicePreviewModal
        isOpen={Boolean(invoicePreviewOrder)}
        order={invoicePreviewOrder}
        customerProfile={profile}
        onClose={() => setInvoicePreviewOrder(null)}
        onDownloadPdf={handleDownloadInvoice}
        isDownloading={Boolean(invoicePreviewOrder && downloadingInvoiceId === invoicePreviewOrder.id)}
      />
      {downloadingPdfOrder && !invoicePreviewOrder && (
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

export default MyOrders;
