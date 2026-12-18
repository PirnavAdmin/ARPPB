import React, { useState, useEffect, useCallback } from 'react';
import {
  Search,
  RefreshCw,
  RotateCcw,
  ArrowDownLeft,
  ArrowUpRight,
  Eye,
  Check,
  XCircle,
  X,
  Calendar,
  Filter,
} from 'lucide-react';
import {
  fetchCentralizedTransactionsApi,
  fetchCentralizedTransactionByIdApi,
} from '../../../services/centralizedTransactionService';
import { formatCurrency } from '../../../utils/formatCurrency';
import { formatDate } from '../../../utils/formatDate';

const STATUS_BADGE = {
  Pending: 'bg-amber-50 text-amber-700 border-amber-200',
  Accepted: 'bg-emerald-50 text-emerald-700 border-emerald-200',
  Confirmed: 'bg-emerald-50 text-emerald-700 border-emerald-200',
  Processing: 'bg-sky-50 text-sky-700 border-sky-200',
  Packed: 'bg-sky-50 text-sky-700 border-sky-200',
  Shipped: 'bg-indigo-50 text-indigo-700 border-indigo-200',
  Delivered: 'bg-emerald-50 text-emerald-700 border-emerald-200',
  Completed: 'bg-emerald-50 text-emerald-700 border-emerald-200',
  Rejected: 'bg-rose-50 text-rose-700 border-rose-200',
  Cancelled: 'bg-slate-100 text-slate-600 border-slate-200',
};

const PAY_BADGE = {
  Paid: 'bg-emerald-50 text-emerald-700 border-emerald-200',
  'Partially Paid': 'bg-amber-50 text-amber-700 border-amber-200',
  Partial: 'bg-amber-50 text-amber-700 border-amber-200',
  Pending: 'bg-rose-50 text-rose-700 border-rose-200',
  Unpaid: 'bg-rose-50 text-rose-700 border-rose-200',
  Cancelled: 'bg-slate-100 text-slate-600 border-slate-200',
};

function SummaryCard({ children, interactive, onClick }) {
  const className = `bg-white border border-slate-200 rounded-xl p-3 text-left ${interactive ? 'cursor-pointer hover:border-teal-400 focus:outline-none focus:ring-2 focus:ring-teal-500/30' : ''}`;
  return interactive
    ? <button type="button" onClick={onClick} className={className}>{children}</button>
    : <div className={className}>{children}</div>;
}

export default function CentralizedTransactionsPanel({
  portal = 'Vendor', // 'Vendor' | 'Middleman'
  refreshTrigger = 0,
  onAcceptOrder,
  onRejectOrder,
  interactiveSummaryCards = false,
}) {
  const [items, setItems] = useState([]);
  const [summary, setSummary] = useState({
    totalCount: 0,
    pendingCount: 0,
    acceptedCount: 0,
    rejectedCount: 0,
    incomingCount: 0,
    outgoingCount: 0,
    totalVolume: 0,
    totalPaid: 0,
    totalOutstanding: 0,
  });
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(null);

  const [filters, setFilters] = useState({
    search: '',
    direction: 'All',
    transactionStatus: 'All',
    paymentStatus: 'All',
    senderRole: 'All',
    receiverRole: 'All',
    product: '',
    fromDate: '',
    toDate: '',
  });
  const [page, setPage] = useState(1);
  const pageSize = 15;
  const [totalPages, setTotalPages] = useState(1);

  const [selectedTxn, setSelectedTxn] = useState(null);
  const [detailLoading, setDetailLoading] = useState(false);

  const loadTransactions = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const data = await fetchCentralizedTransactionsApi({
        ...filters,
        page,
        pageSize,
      });
      setItems(Array.isArray(data?.items) ? data.items : []);
      if (data?.summary) setSummary(data.summary);
      setTotalPages(Math.max(1, Number(data?.totalPages || 1)));
    } catch (err) {
      setError(err?.response?.data?.message || err?.message || 'Failed to load centralized transactions.');
    } finally {
      setLoading(false);
    }
  }, [filters, page]);

  useEffect(() => {
    loadTransactions();
  }, [loadTransactions, refreshTrigger]);

  const handleFilterChange = (key, value) => {
    setFilters((prev) => ({ ...prev, [key]: value }));
    setPage(1);
  };

  const resetFilters = () => {
    setFilters({
      search: '',
      direction: 'All',
      transactionStatus: 'All',
      paymentStatus: 'All',
      senderRole: 'All',
      receiverRole: 'All',
      product: '',
      fromDate: '',
      toDate: '',
    });
    setPage(1);
  };

  const selectSummary = (filterUpdates) => {
    setFilters((prev) => ({
      ...prev,
      search: '',
      direction: 'All',
      transactionStatus: 'All',
      paymentStatus: 'All',
      senderRole: 'All',
      receiverRole: 'All',
      product: '',
      fromDate: '',
      toDate: '',
      ...filterUpdates,
    }));
    setPage(1);
  };

  const openDetails = async (row) => {
    setSelectedTxn(row);
    setDetailLoading(true);
    try {
      const fresh = await fetchCentralizedTransactionByIdApi(row.transactionId);
      if (fresh) setSelectedTxn(fresh);
    } catch {
      // Keep row snapshot if detail call fails
    } finally {
      setDetailLoading(false);
    }
  };

  return (
    <div className="space-y-4">
      {/* KPI Summary Strip */}
      <div className="grid grid-cols-2 sm:grid-cols-4 lg:grid-cols-6 gap-3">
        <SummaryCard interactive={interactiveSummaryCards} onClick={() => selectSummary({})}>
          <div className="text-[11px] font-medium text-slate-500 uppercase">Total Synced</div>
          <div className="text-lg font-bold text-slate-900 mt-0.5">{summary.totalCount || 0}</div>
          <div className="text-[11px] text-slate-500">
            In: {summary.incomingCount || 0} • Out: {summary.outgoingCount || 0}
          </div>
        </SummaryCard>
        <SummaryCard interactive={interactiveSummaryCards} onClick={() => selectSummary({ transactionStatus: 'Pending' })}>
          <div className="text-[11px] font-medium text-amber-600 uppercase">Pending</div>
          <div className="text-lg font-bold text-amber-700 mt-0.5">{summary.pendingCount || 0}</div>
          <div className="text-[11px] text-slate-500">Awaiting decision</div>
        </SummaryCard>
        <SummaryCard interactive={interactiveSummaryCards} onClick={() => selectSummary({ transactionStatus: 'Accepted' })}>
          <div className="text-[11px] font-medium text-emerald-600 uppercase">Accepted</div>
          <div className="text-lg font-bold text-emerald-700 mt-0.5">{summary.acceptedCount || 0}</div>
          <div className="text-[11px] text-slate-500">Stock &amp; ledger synced</div>
        </SummaryCard>
        <SummaryCard interactive={interactiveSummaryCards} onClick={() => selectSummary({ transactionStatus: 'Rejected' })}>
          <div className="text-[11px] font-medium text-rose-600 uppercase">Rejected</div>
          <div className="text-lg font-bold text-rose-700 mt-0.5">{summary.rejectedCount || 0}</div>
          <div className="text-[11px] text-slate-500">No stock impact</div>
        </SummaryCard>
        <SummaryCard interactive={interactiveSummaryCards} onClick={() => selectSummary({ transactionStatus: 'Accepted' })}>
          <div className="text-[11px] font-medium text-slate-500 uppercase">Confirmed Volume</div>
          <div className="text-lg font-bold text-slate-900 mt-0.5">{formatCurrency(summary.totalVolume || 0)}</div>
          <div className="text-[11px] text-emerald-600">Paid: {formatCurrency(summary.totalPaid || 0)}</div>
        </SummaryCard>
        <SummaryCard interactive={interactiveSummaryCards} onClick={() => selectSummary({ paymentStatus: 'Pending' })}>
          <div className="text-[11px] font-medium text-slate-500 uppercase">Outstanding Balance</div>
          <div className="text-lg font-bold text-rose-700 mt-0.5">{formatCurrency(summary.totalOutstanding || 0)}</div>
          <div className="text-[11px] text-slate-500">Synced across portals</div>
        </SummaryCard>
      </div>

      {/* Filters Toolbar */}
      <div className="bg-white border border-slate-200 rounded-xl p-4 space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div className="flex items-center gap-2 text-xs font-semibold text-slate-700">
            <Filter className="w-4 h-4 text-teal-600" />
            <span>Centralized Inter-Portal Transaction Filters ({portal} View)</span>
          </div>
          <div className="flex items-center gap-2">
            <button
              type="button"
              onClick={resetFilters}
              className="inline-flex items-center gap-1.5 px-2.5 py-1.5 text-xs font-medium text-slate-600 bg-slate-50 hover:bg-slate-100 border border-slate-200 rounded-lg cursor-pointer"
            >
              <RotateCcw className="w-3.5 h-3.5" />
              Reset
            </button>
            <button
              type="button"
              onClick={loadTransactions}
              disabled={loading}
              className="inline-flex items-center gap-1.5 px-3 py-1.5 text-xs font-semibold text-teal-700 bg-teal-50 hover:bg-teal-100 border border-teal-200 rounded-lg cursor-pointer disabled:opacity-50"
            >
              <RefreshCw className={`w-3.5 h-3.5 ${loading ? 'animate-spin' : ''}`} />
              Sync Now
            </button>
          </div>
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 xl:grid-cols-5 gap-2.5">
          <div className="relative">
            <Search className="w-3.5 h-3.5 text-slate-400 absolute left-3 top-1/2 -translate-y-1/2" />
            <input
              type="text"
              value={filters.search}
              onChange={(e) => handleFilterChange('search', e.target.value)}
              placeholder="Transaction ID, party, product..."
              className="w-full pl-8 pr-3 py-2 text-xs border border-slate-200 rounded-lg focus:outline-none focus:ring-2 focus:ring-teal-500/20 focus:border-teal-500"
            />
          </div>

          <select
            value={filters.direction}
            onChange={(e) => handleFilterChange('direction', e.target.value)}
            className="px-3 py-2 text-xs border border-slate-200 rounded-lg bg-white"
          >
            <option value="All">Direction: All (In &amp; Out)</option>
            <option value="Incoming">Incoming Only</option>
            <option value="Outgoing">Outgoing Only</option>
          </select>

          <select
            value={filters.transactionStatus}
            onChange={(e) => handleFilterChange('transactionStatus', e.target.value)}
            className="px-3 py-2 text-xs border border-slate-200 rounded-lg bg-white"
          >
            <option value="All">Txn Status: All</option>
            <option value="Pending">Pending</option>
            <option value="Accepted">Accepted</option>
            <option value="Processing">Processing</option>
            <option value="Packed">Packed</option>
            <option value="Shipped">Shipped</option>
            <option value="Delivered">Delivered</option>
            <option value="Completed">Completed</option>
            <option value="Rejected">Rejected</option>
            <option value="Cancelled">Cancelled</option>
          </select>

          <select
            value={filters.paymentStatus}
            onChange={(e) => handleFilterChange('paymentStatus', e.target.value)}
            className="px-3 py-2 text-xs border border-slate-200 rounded-lg bg-white"
          >
            <option value="All">Payment Status: All</option>
            <option value="Pending">Pending</option>
            <option value="Partially Paid">Partially Paid</option>
            <option value="Paid">Paid</option>
          </select>

          <input
            type="text"
            value={filters.product}
            onChange={(e) => handleFilterChange('product', e.target.value)}
            placeholder="Filter by product..."
            className="px-3 py-2 text-xs border border-slate-200 rounded-lg"
          />

          <select
            value={filters.senderRole}
            onChange={(e) => handleFilterChange('senderRole', e.target.value)}
            className="px-3 py-2 text-xs border border-slate-200 rounded-lg bg-white"
          >
            <option value="All">Sender Portal: All</option>
            <option value="Farmer">Sender: Farmer</option>
            <option value="Middleman">Sender: Middleman</option>
            <option value="Vendor">Sender: Vendor</option>
            <option value="Customer">Sender: Customer</option>
          </select>

          <select
            value={filters.receiverRole}
            onChange={(e) => handleFilterChange('receiverRole', e.target.value)}
            className="px-3 py-2 text-xs border border-slate-200 rounded-lg bg-white"
          >
            <option value="All">Receiver Portal: All</option>
            <option value="Farmer">Receiver: Farmer</option>
            <option value="Middleman">Receiver: Middleman</option>
            <option value="Vendor">Receiver: Vendor</option>
            <option value="Customer">Receiver: Customer</option>
          </select>

          <div className="flex items-center gap-1.5">
            <Calendar className="w-3.5 h-3.5 text-slate-400 shrink-0" />
            <input
              type="date"
              value={filters.fromDate}
              onChange={(e) => handleFilterChange('fromDate', e.target.value)}
              className="w-full px-2 py-1.5 text-xs border border-slate-200 rounded-lg"
              title="From Date"
            />
          </div>

          <div className="flex items-center gap-1.5">
            <Calendar className="w-3.5 h-3.5 text-slate-400 shrink-0" />
            <input
              type="date"
              value={filters.toDate}
              onChange={(e) => handleFilterChange('toDate', e.target.value)}
              className="w-full px-2 py-1.5 text-xs border border-slate-200 rounded-lg"
              title="To Date"
            />
          </div>
        </div>
      </div>

      {error && (
        <div className="p-3 bg-rose-50 border border-rose-200 text-rose-700 text-xs rounded-xl">
          {error}
        </div>
      )}

      {/* Synchronized Table */}
      <div className="bg-white border border-slate-200 rounded-xl overflow-hidden">
        <div className="overflow-x-auto">
          <table className="w-full text-left border-collapse min-w-[1100px]">
            <thead>
              <tr className="bg-slate-50 border-b border-slate-200 text-[11px] font-bold text-slate-600 uppercase tracking-wider">
                <th className="py-2.5 px-3.5">Transaction ID</th>
                <th className="py-2.5 px-3.5">Date</th>
                <th className="py-2.5 px-3.5">Direction</th>
                <th className="py-2.5 px-3.5">Sender (Name &amp; Role)</th>
                <th className="py-2.5 px-3.5">Receiver (Name &amp; Role)</th>
                <th className="py-2.5 px-3.5">Product &amp; Qty</th>
                <th className="py-2.5 px-3.5 text-right">Total</th>
                <th className="py-2.5 px-3.5 text-right">Paid / Due</th>
                <th className="py-2.5 px-3.5 text-center">Txn Status</th>
                <th className="py-2.5 px-3.5 text-center">OTP Status</th>
                <th className="py-2.5 px-3.5 text-center">Payment Status</th>
                <th className="py-2.5 px-3.5 text-center">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-200 text-xs text-slate-700">
              {loading && items.length === 0 ? (
                <tr>
                  <td colSpan={12} className="py-8 text-center text-slate-500">
                    Synchronizing inter-portal transactions...
                  </td>
                </tr>
              ) : items.length === 0 ? (
                <tr>
                  <td colSpan={12} className="py-8 text-center text-slate-500">
                    No centralized inter-portal transactions match the current filters.
                  </td>
                </tr>
              ) : (
                items.map((row) => {
                  const isIncoming = row.direction === 'Incoming';
                  const canDecide =
                    isIncoming &&
                    String(row.transactionStatus || '').toLowerCase() === 'pending' &&
                    onAcceptOrder &&
                    onRejectOrder;

                  return (
                    <tr key={row.transactionId} className="hover:bg-slate-50/70 transition-colors">
                      <td className="py-3 px-3.5 font-mono font-bold text-teal-700 whitespace-nowrap">
                        <button
                          type="button"
                          onClick={() => openDetails(row)}
                          className="hover:underline cursor-pointer"
                        >
                          {row.transactionId}
                        </button>
                      </td>
                      <td className="py-3 px-3.5 text-slate-500 whitespace-nowrap">
                        {formatDate(row.transactionDate)}
                      </td>
                      <td className="py-3 px-3.5 whitespace-nowrap">
                        <span
                          className={`inline-flex items-center gap-1 px-2 py-0.5 rounded-full text-[11px] font-semibold border ${
                            isIncoming
                              ? 'bg-sky-50 text-sky-700 border-sky-200'
                              : 'bg-indigo-50 text-indigo-700 border-indigo-200'
                          }`}
                        >
                          {isIncoming ? (
                            <ArrowDownLeft className="w-3 h-3" />
                          ) : (
                            <ArrowUpRight className="w-3 h-3" />
                          )}
                          {row.direction}
                        </span>
                      </td>
                      <td className="py-3 px-3.5">
                        <div className="font-semibold text-slate-800">{row.senderName}</div>
                        <div className="text-[11px] text-slate-500">
                          {row.senderRole} {row.senderCode ? `• ${row.senderCode}` : ''}
                        </div>
                      </td>
                      <td className="py-3 px-3.5">
                        <div className="font-semibold text-slate-800">{row.receiverName}</div>
                        <div className="text-[11px] text-slate-500">
                          {row.receiverRole} {row.receiverCode ? `• ${row.receiverCode}` : ''}
                        </div>
                      </td>
                      <td className="py-3 px-3.5">
                        <div className="font-semibold text-slate-800">{row.productName}</div>
                        <div className="text-[11px] text-slate-500">
                          {row.quantity} {row.unit} @ {formatCurrency(row.unitPrice)}/{row.unit}
                        </div>
                      </td>
                      <td className="py-3 px-3.5 text-right font-bold text-slate-900 whitespace-nowrap">
                        {formatCurrency(row.totalAmount)}
                      </td>
                      <td className="py-3 px-3.5 text-right whitespace-nowrap">
                        <div className="text-emerald-700 font-semibold">
                          {formatCurrency(row.paidAmount)}
                        </div>
                        <div className="text-[11px] text-rose-600">
                          Due: {formatCurrency(row.outstandingAmount)}
                        </div>
                      </td>
                      <td className="py-3 px-3.5 text-center whitespace-nowrap">
                        <span
                          className={`inline-flex px-2 py-0.5 rounded-full text-[11px] font-semibold border ${
                            STATUS_BADGE[row.transactionStatus] || STATUS_BADGE.Pending
                          }`}
                        >
                          {row.transactionStatus}
                        </span>
                      </td>
                      <td className="py-3 px-3.5 text-center whitespace-nowrap">
                        <span className="inline-flex px-2 py-0.5 rounded-full text-[11px] font-medium bg-slate-100 text-slate-700 border border-slate-200">
                          {row.otpStatus || 'Pending'}
                        </span>
                      </td>
                      <td className="py-3 px-3.5 text-center whitespace-nowrap">
                        <span
                          className={`inline-flex px-2 py-0.5 rounded-full text-[11px] font-semibold border ${
                            PAY_BADGE[row.paymentStatus] || PAY_BADGE.Pending
                          }`}
                        >
                          {row.paymentStatus}
                        </span>
                      </td>
                      <td className="py-3 px-3.5 text-center whitespace-nowrap">
                        <div className="inline-flex items-center gap-1.5">
                          <button
                            type="button"
                            onClick={() => openDetails(row)}
                            className="p-1.5 text-slate-600 hover:text-teal-700 hover:bg-teal-50 rounded-lg cursor-pointer"
                            title="View Synchronized Details"
                          >
                            <Eye className="w-4 h-4" />
                          </button>
                          {canDecide && (
                            <>
                              <button
                                type="button"
                                onClick={() => onAcceptOrder(row)}
                                className="inline-flex items-center gap-1 px-2 py-1 text-[11px] font-semibold bg-emerald-600 text-white hover:bg-emerald-700 rounded-lg cursor-pointer"
                              >
                                <Check className="w-3 h-3" /> Accept
                              </button>
                              <button
                                type="button"
                                onClick={() => onRejectOrder(row)}
                                className="inline-flex items-center gap-1 px-2 py-1 text-[11px] font-semibold bg-rose-600 text-white hover:bg-rose-700 rounded-lg cursor-pointer"
                              >
                                <XCircle className="w-3 h-3" /> Reject
                              </button>
                            </>
                          )}
                        </div>
                      </td>
                    </tr>
                  );
                })
              )}
            </tbody>
          </table>
        </div>

        {/* Pagination */}
        <div className="flex items-center justify-between px-4 py-2.5 border-t border-slate-200 bg-slate-50 text-xs text-slate-600">
          <span>
            Page {page} of {totalPages}
          </span>
          <div className="flex items-center gap-2">
            <button
              type="button"
              disabled={page <= 1}
              onClick={() => setPage((p) => Math.max(1, p - 1))}
              className="px-2.5 py-1 border border-slate-200 rounded-lg bg-white disabled:opacity-50 cursor-pointer"
            >
              Previous
            </button>
            <button
              type="button"
              disabled={page >= totalPages}
              onClick={() => setPage((p) => Math.min(totalPages, p + 1))}
              className="px-2.5 py-1 border border-slate-200 rounded-lg bg-white disabled:opacity-50 cursor-pointer"
            >
              Next
            </button>
          </div>
        </div>
      </div>

      {/* Synchronized Transaction Detail Modal */}
      {selectedTxn && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs">
          <div className="w-full max-w-lg bg-white rounded-2xl shadow-2xl border border-slate-200 overflow-hidden">
            <div className="flex items-center justify-between px-5 py-3.5 bg-slate-50 border-b border-slate-200">
              <div>
                <h3 className="text-sm font-bold text-slate-900">
                  Synchronized Transaction Details
                </h3>
                <p className="text-xs font-mono text-teal-700">{selectedTxn.transactionId}</p>
              </div>
              <button
                type="button"
                onClick={() => setSelectedTxn(null)}
                className="p-1.5 text-slate-400 hover:text-slate-600 rounded-lg cursor-pointer"
              >
                <X className="w-4 h-4" />
              </button>
            </div>
            <div className="p-5 space-y-3 text-xs">
              {detailLoading && (
                <div className="text-slate-500">Refreshing latest synchronized record...</div>
              )}
              <div className="grid grid-cols-2 gap-3 bg-slate-50 p-3 rounded-xl">
                <div>
                  <span className="text-slate-500">Sender ({selectedTxn.senderRole})</span>
                  <div className="font-semibold text-slate-900">{selectedTxn.senderName}</div>
                  <div className="text-slate-500">{selectedTxn.senderCode || '—'}</div>
                </div>
                <div>
                  <span className="text-slate-500">Receiver ({selectedTxn.receiverRole})</span>
                  <div className="font-semibold text-slate-900">{selectedTxn.receiverName}</div>
                  <div className="text-slate-500">{selectedTxn.receiverCode || '—'}</div>
                </div>
              </div>
              <div className="grid grid-cols-2 gap-3">
                <div>
                  <span className="text-slate-500">Product</span>
                  <div className="font-semibold text-slate-900">
                    {selectedTxn.productName} ({selectedTxn.variety})
                  </div>
                </div>
                <div>
                  <span className="text-slate-500">Quantity &amp; Rate</span>
                  <div className="font-semibold text-slate-900">
                    {selectedTxn.quantity} {selectedTxn.unit} @ {formatCurrency(selectedTxn.unitPrice)}
                  </div>
                </div>
                <div>
                  <span className="text-slate-500">Total Amount</span>
                  <div className="font-bold text-slate-900">{formatCurrency(selectedTxn.totalAmount)}</div>
                </div>
                <div>
                  <span className="text-slate-500">Paid / Outstanding</span>
                  <div className="font-semibold">
                    <span className="text-emerald-700">{formatCurrency(selectedTxn.paidAmount)}</span>
                    {' / '}
                    <span className="text-rose-600">{formatCurrency(selectedTxn.outstandingAmount)}</span>
                  </div>
                </div>
                <div>
                  <span className="text-slate-500">Transaction Status</span>
                  <div className="font-semibold">{selectedTxn.transactionStatus}</div>
                </div>
                <div>
                  <span className="text-slate-500">OTP Status</span>
                  <div className="font-semibold">{selectedTxn.otpStatus || 'Pending'}</div>
                </div>
                <div>
                  <span className="text-slate-500">Payment Status</span>
                  <div className="font-semibold">{selectedTxn.paymentStatus}</div>
                </div>
              </div>
              {selectedTxn.rejectionReason && (
                <div className="p-3 bg-rose-50 border border-rose-200 rounded-xl text-rose-700">
                  <span className="font-semibold">Rejection Reason: </span>
                  {selectedTxn.rejectionReason}
                </div>
              )}
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
