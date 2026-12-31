import React, { useState } from 'react';
import {
  TrendingUp, ShoppingCart, Wallet, Banknote, Smartphone, Landmark,
  AlertTriangle, Package, Clock, Tag, Plus, RotateCcw, Calendar,
} from 'lucide-react';
import { formatCurrency } from '../../utils/formatCurrency';

export default function PosDashboardView({
  dashboard,
  orders = [],
  products = [],
  pendingCount = 0,
  onNavigate,
  onOpenInvoice,
}) {
  const [dateRange, setDateRange] = useState('Today');
  const [chartPeriod, setChartPeriod] = useState('Week');

  const todaySales = Number(dashboard?.todayPosSales || 0);
  const todayOrders = Number(dashboard?.todayOrders || 0);
  const cash = Number(dashboard?.cashCollections || 0);
  const upi = Number(dashboard?.upiCollections || 0);
  const bank = Number(dashboard?.bankCollections || 0);
  const pendingBal = Number(dashboard?.pendingAmount || 0);
  const lowStock = Number(dashboard?.lowStockCount || 0);
  const outOfStock = Number(dashboard?.outOfStockCount || 0);
  const stockAlerts = lowStock + outOfStock;
  const inStockCount = products.filter((p) => Number(p.availableStock) > 0).length;

  const totalCollections = cash + upi + bank;
  const cashPct = totalCollections > 0 ? Math.round((cash / totalCollections) * 100) : 0;
  const upiPct = totalCollections > 0 ? Math.round((upi / totalCollections) * 100) : 0;
  const bankPct = totalCollections > 0 ? Math.max(0, 100 - cashPct - upiPct) : 0;

  return (
    <div className="space-y-4">
      {/* Row 1: Title, Date Filter & Quick Actions */}
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h2 className="text-xl font-extrabold text-[#0F172A]">Dashboard</h2>
          <p className="text-xs text-[#64748B]">Real-time store analytics &amp; collections</p>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <div className="inline-flex items-center gap-1.5 bg-white border border-[#E2E8F0] rounded-xl px-2.5 h-9 text-xs font-semibold text-[#0F172A]">
            <Calendar className="w-3.5 h-3.5 text-[#008A45]" />
            <select
              value={dateRange}
              onChange={(e) => setDateRange(e.target.value)}
              className="bg-transparent outline-none cursor-pointer"
            >
              {['Today', 'Yesterday', 'Last 7 Days', 'Last 30 Days', 'This Month'].map((d) => (
                <option key={d} value={d}>{d}</option>
              ))}
            </select>
          </div>
          <button
            type="button"
            onClick={() => onNavigate?.('billing')}
            className="h-9 inline-flex items-center gap-1.5 px-3.5 rounded-xl bg-[#008A45] text-white text-xs font-bold hover:bg-[#00552D] transition-colors cursor-pointer"
          >
            <Plus className="w-3.5 h-3.5" /> New Bill
          </button>
          <button
            type="button"
            onClick={() => onNavigate?.('products')}
            className="h-9 inline-flex items-center gap-1.5 px-3 rounded-xl bg-white border border-[#E2E8F0] text-xs font-bold text-[#0F172A] hover:bg-[#F8FAFC] cursor-pointer"
          >
            Add Product
          </button>
          <button
            type="button"
            onClick={() => onNavigate?.('returns')}
            className="h-9 inline-flex items-center gap-1.5 px-3 rounded-xl bg-white border border-[#E2E8F0] text-xs font-bold text-[#0F172A] hover:bg-[#F8FAFC] cursor-pointer"
          >
            <RotateCcw className="w-3.5 h-3.5" /> Sales Return
          </button>
        </div>
      </div>

      {/* Row 2 & 3: 8 KPI Cards */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3.5">
        <button
          type="button"
          onClick={() => onNavigate?.('orders')}
          className="text-left rounded-2xl p-4 bg-gradient-to-br from-[#004D40] to-[#008A45] text-white shadow-sm hover:-translate-y-0.5 transition-transform cursor-pointer"
        >
          <div className="flex items-center justify-between">
            <span className="text-[11px] font-semibold text-white/80 uppercase">Today&apos;s Sales</span>
            <TrendingUp className="w-4 h-4 text-[#D9F99D]" />
          </div>
          <div className="text-2xl font-extrabold mt-1 tabular-nums">{formatCurrency(todaySales)}</div>
          <div className="text-[11px] text-white/75 mt-1">{dateRange}</div>
        </button>

        {[
          ['Orders', todayOrders, 'bg-blue-50/70 border-blue-200 text-blue-900', ShoppingCart, 'orders'],
          ['Gross Profit', '₹0.00', 'bg-purple-50/70 border-purple-200 text-purple-900', TrendingUp, 'reports'],
          ['Pending Balance', formatCurrency(pendingBal), 'bg-orange-50/70 border-orange-200 text-orange-900', Wallet, 'orders'],
          ['Cash', formatCurrency(cash), 'bg-emerald-50/70 border-emerald-200 text-emerald-900', Banknote, 'payments'],
          ['UPI', formatCurrency(upi), 'bg-indigo-50/70 border-indigo-200 text-indigo-900', Smartphone, 'payments'],
          ['Bank', formatCurrency(bank), 'bg-amber-50/70 border-amber-200 text-amber-900', Landmark, 'payments'],
          ['Stock Alerts', stockAlerts, 'bg-red-50/70 border-red-200 text-red-900', AlertTriangle, 'inventory'],
        ].map(([label, val, cls, Icon, target]) => (
          <button
            key={label}
            type="button"
            onClick={() => onNavigate?.(target)}
            className={`text-left rounded-2xl border p-4 hover:-translate-y-0.5 transition-transform cursor-pointer ${cls}`}
          >
            <div className="flex items-center justify-between">
              <span className="text-[11px] font-semibold opacity-75 uppercase">{label}</span>
              <Icon className="w-4 h-4 opacity-80" />
            </div>
            <div className="text-2xl font-extrabold mt-1 tabular-nums">{val}</div>
          </button>
        ))}
      </div>

      {/* Row 4: Sales & Profit Chart (46%) | Payment Mix Donut (28%) | Inventory Summary (26%) */}
      <div className="grid grid-cols-1 lg:grid-cols-12 gap-3.5">
        <div className="lg:col-span-5 bg-white border border-[#E2E8F0] rounded-2xl p-4 space-y-3">
          <div className="flex items-center justify-between gap-2">
            <h3 className="text-sm font-extrabold text-[#0F172A]">Sales &amp; Profit</h3>
            <div className="flex gap-1 text-[11px]">
              {['Day', 'Week', 'Month', 'Year'].map((p) => (
                <button
                  key={p}
                  type="button"
                  onClick={() => setChartPeriod(p)}
                  className={`px-2 py-0.5 rounded-lg font-semibold cursor-pointer ${
                    chartPeriod === p ? 'bg-[#004D40] text-white' : 'bg-[#F1F5F9] text-[#64748B]'
                  }`}
                >
                  {p}
                </button>
              ))}
            </div>
          </div>
          <svg viewBox="0 0 320 130" className="w-full h-36">
            {[25, 55, 85, 115].map((y) => (
              <line key={y} x1="28" y1={y} x2="312" y2={y} stroke="#E2E8F0" strokeDasharray="3 3" />
            ))}
            <line x1="28" y1="15" x2="28" y2="115" stroke="#CBD5E1" />
            <line x1="28" y1="115" x2="312" y2="115" stroke="#CBD5E1" />
            <polyline
              fill="none"
              stroke="#00994D"
              strokeWidth="2.5"
              points={todaySales > 0 ? '28,110 85,90 145,75 210,55 270,40 312,30' : '28,114 312,114'}
            />
            <polyline
              fill="none"
              stroke="#8B5CF6"
              strokeWidth="2"
              points="28,114 312,114"
            />
          </svg>
          <div className="flex items-center gap-4 text-[11px] text-[#64748B]">
            <span className="inline-flex items-center gap-1.5"><span className="w-2.5 h-2.5 rounded-full bg-[#00994D]" /> Sales</span>
            <span className="inline-flex items-center gap-1.5"><span className="w-2.5 h-2.5 rounded-full bg-[#8B5CF6]" /> Gross Profit</span>
          </div>
        </div>

        <div className="lg:col-span-4 bg-white border border-[#E2E8F0] rounded-2xl p-4 space-y-3">
          <h3 className="text-sm font-extrabold text-[#0F172A]">Payment Mix</h3>
          <div className="flex items-center gap-4">
            <div className="relative w-28 h-28 shrink-0 flex items-center justify-center">
              <svg viewBox="0 0 36 36" className="w-full h-full -rotate-90">
                <circle cx="18" cy="18" r="14" fill="none" stroke="#E2E8F0" strokeWidth="4" />
                {totalCollections > 0 && (
                  <>
                    <circle cx="18" cy="18" r="14" fill="none" stroke="#10B981" strokeWidth="4" strokeDasharray={`${cashPct} 100`} />
                    <circle cx="18" cy="18" r="14" fill="none" stroke="#4F46E5" strokeWidth="4" strokeDasharray={`${upiPct} 100`} strokeDashoffset={-cashPct} />
                    <circle cx="18" cy="18" r="14" fill="none" stroke="#FBBF24" strokeWidth="4" strokeDasharray={`${bankPct} 100`} strokeDashoffset={-(cashPct + upiPct)} />
                  </>
                )}
              </svg>
              <div className="absolute text-center">
                <div className="text-[10px] text-[#64748B]">Total</div>
                <div className="text-xs font-extrabold text-[#0F172A]">{formatCurrency(totalCollections)}</div>
              </div>
            </div>
            <div className="flex-1 space-y-1.5 text-xs">
              {[
                ['UPI', upi, upiPct, 'bg-indigo-600'],
                ['Cash', cash, cashPct, 'bg-emerald-500'],
                ['Bank', bank, bankPct, 'bg-amber-400'],
              ].map(([m, amt, pct, dot]) => (
                <div key={m} className="flex items-center justify-between gap-2">
                  <span className="inline-flex items-center gap-1.5 text-[#64748B]">
                    <span className={`w-2 h-2 rounded-full ${dot}`} /> {m}
                  </span>
                  <span className="font-bold text-[#0F172A] tabular-nums">{formatCurrency(amt)} ({pct}%)</span>
                </div>
              ))}
            </div>
          </div>
        </div>

        <div className="lg:col-span-3 bg-white border border-[#E2E8F0] rounded-2xl p-4 space-y-2.5">
          <h3 className="text-sm font-extrabold text-[#0F172A]">Inventory</h3>
          {[
            ['Out of Stock', outOfStock, 'bg-red-50 text-red-700', AlertTriangle, 'inventory'],
            ['Low Stock', lowStock, 'bg-orange-50 text-orange-700', AlertTriangle, 'inventory'],
            ['Expiring Soon', 0, 'bg-purple-50 text-purple-700', Clock, 'inventory'],
            ['In Stock', inStockCount, 'bg-emerald-50 text-emerald-700', Package, 'inventory'],
            ['Pending Pricing', pendingCount, 'bg-amber-50 text-amber-700', Tag, 'products'],
          ].map(([label, cnt, badgeCls, Icon, target]) => (
            <button
              key={label}
              type="button"
              onClick={() => onNavigate?.(target)}
              className="w-full flex items-center justify-between py-1 px-2 rounded-lg hover:bg-[#F8FAFC] text-xs cursor-pointer"
            >
              <span className="inline-flex items-center gap-2 text-[#0F172A] font-medium">
                <Icon className="w-3.5 h-3.5 text-[#64748B]" /> {label}
              </span>
              <span className={`px-2 py-0.5 rounded-full font-bold tabular-nums ${badgeCls}`}>{cnt}</span>
            </button>
          ))}
        </div>
      </div>

      {/* Row 5: Recent Transactions (55%) | Top Selling Products (45%) */}
      <div className="grid grid-cols-1 lg:grid-cols-12 gap-3.5">
        <div className="lg:col-span-7 bg-white border border-[#E2E8F0] rounded-2xl overflow-hidden">
          <div className="px-4 py-3 border-b border-[#E2E8F0] flex items-center justify-between">
            <h3 className="text-sm font-extrabold text-[#0F172A]">Recent Transactions</h3>
            <button type="button" onClick={() => onNavigate?.('orders')} className="text-xs font-bold text-[#008A45] cursor-pointer">View All</button>
          </div>
          <div className="overflow-x-auto">
            <table className="w-full text-xs">
              <thead className="bg-[#F8FAFC] text-[#64748B]">
                <tr>
                  <th className="p-2.5 text-left">Invoice</th>
                  <th className="p-2.5 text-left">Customer</th>
                  <th className="p-2.5 text-right">Amount</th>
                  <th className="p-2.5 text-left">Status</th>
                </tr>
              </thead>
              <tbody>
                {orders.length === 0 ? (
                  <tr><td colSpan={4} className="p-6 text-center text-[#64748B]">No transactions yet. Complete your first sale to see invoices here.</td></tr>
                ) : (
                  orders.slice(0, 6).map((o) => (
                    <tr key={o.id} onClick={() => onOpenInvoice?.(o)} className="border-t border-[#F1F5F9] hover:bg-[#F8FAFC] cursor-pointer">
                      <td className="p-2.5 font-mono font-bold text-[#00552D]">{o.invoiceNumber}</td>
                      <td className="p-2.5">{o.customerName || 'Walk-in Customer'}</td>
                      <td className="p-2.5 text-right font-bold tabular-nums">{formatCurrency(o.grandTotal)}</td>
                      <td className="p-2.5 font-semibold">{o.paymentStatus}</td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>

        <div className="lg:col-span-5 bg-white border border-[#E2E8F0] rounded-2xl overflow-hidden">
          <div className="px-4 py-3 border-b border-[#E2E8F0] flex items-center justify-between">
            <h3 className="text-sm font-extrabold text-[#0F172A]">Top Selling Products</h3>
            <button type="button" onClick={() => onNavigate?.('products')} className="text-xs font-bold text-[#008A45] cursor-pointer">View All</button>
          </div>
          <div className="overflow-x-auto">
            <table className="w-full text-xs">
              <thead className="bg-[#F8FAFC] text-[#64748B]">
                <tr>
                  <th className="p-2.5 text-left">Product</th>
                  <th className="p-2.5 text-right">Stock</th>
                  <th className="p-2.5 text-right">Price</th>
                </tr>
              </thead>
              <tbody>
                {products.length === 0 ? (
                  <tr><td colSpan={3} className="p-6 text-center text-[#64748B]">No products yet. Add products to see top performers.</td></tr>
                ) : (
                  products.slice(0, 6).map((p) => (
                    <tr key={p.id} className="border-t border-[#F1F5F9]">
                      <td className="p-2.5 font-semibold">{p.name}</td>
                      <td className="p-2.5 text-right tabular-nums">{p.availableStock} {p.unit}</td>
                      <td className="p-2.5 text-right font-bold tabular-nums">{formatCurrency(p.sellingPrice)}</td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </div>
  );
}
