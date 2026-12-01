import React from 'react';
import { formatINR } from '../../../../utils/middleman/formatters';

export const LedgerSummary = ({ metrics }) => {
  const {
    totalPurchaseValue,
    totalSalesValue,
    expectedPayables,
    expectedReceivables,
    amountReceived,
    netOutstanding,
    grossProfit,
  } = metrics;

  return (
    <div className="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-7 gap-3">
      {/* 1. Total Purchases */}
      <div className="p-3.5 bg-white rounded-2xl border border-brand-border shadow-xs">
        <span className="text-[11px] font-semibold text-brand-muted block truncate">1. Purchases</span>
        <span className="text-sm sm:text-base font-extrabold text-[#1F2937] mt-1 block truncate">
          {formatINR(totalPurchaseValue)}
        </span>
        <span className="text-[10px] text-brand-muted">Procured stock</span>
      </div>

      {/* 2. Total Sales */}
      <div className="p-3.5 bg-white rounded-2xl border border-brand-border shadow-xs">
        <span className="text-[11px] font-semibold text-brand-muted block truncate">2. Sales</span>
        <span className="text-sm sm:text-base font-extrabold text-brand-primary mt-1 block truncate">
          {formatINR(totalSalesValue)}
        </span>
        <span className="text-[10px] text-brand-muted">Total billing</span>
      </div>

      {/* 3. Total Payables */}
      <div className="p-3.5 bg-white rounded-2xl border border-brand-border shadow-xs">
        <span className="text-[11px] font-semibold text-brand-error block truncate">3. Payables Due</span>
        <span className="text-sm sm:text-base font-extrabold text-brand-error mt-1 block truncate">
          {formatINR(expectedPayables)}
        </span>
        <span className="text-[10px] text-brand-muted">Owed to farmers</span>
      </div>

      {/* 4. Total Receivables */}
      <div className="p-3.5 bg-white rounded-2xl border border-brand-border shadow-xs">
        <span className="text-[11px] font-semibold text-[#15803D] block truncate">4. Receivables</span>
        <span className="text-sm sm:text-base font-extrabold text-[#15803D] mt-1 block truncate">
          {formatINR(expectedReceivables)}
        </span>
        <span className="text-[10px] text-brand-muted">Due from buyers</span>
      </div>

      {/* 5. Amount Received */}
      <div className="p-3.5 bg-white rounded-2xl border border-brand-border shadow-xs">
        <span className="text-[11px] font-semibold text-brand-muted block truncate">5. Settled Cash</span>
        <span className="text-sm sm:text-base font-extrabold text-[#1F2937] mt-1 block truncate">
          {formatINR(amountReceived)}
        </span>
        <span className="text-[10px] text-brand-muted">Inward receipts</span>
      </div>

      {/* 6. Net Outstanding Balance */}
      <div className="p-3.5 bg-white rounded-2xl border border-brand-border shadow-xs">
        <span className="text-[11px] font-semibold text-brand-primary block truncate">6. Net Position</span>
        <span
          className={`text-sm sm:text-base font-extrabold mt-1 block truncate ${
            netOutstanding >= 0 ? 'text-[#15803D]' : 'text-brand-error'
          }`}
        >
          {formatINR(netOutstanding)}
        </span>
        <span className="text-[10px] text-brand-muted">Recv − Pay</span>
      </div>

      {/* 7. Gross Profit */}
      <div className="p-3.5 bg-teal-50/60 rounded-2xl border border-teal-100 shadow-xs col-span-2 sm:col-span-1">
        <span className="text-[11px] font-bold text-brand-primary block truncate">7. Gross Profit</span>
        <span className="text-sm sm:text-base font-black text-brand-primary mt-1 block truncate">
          {formatINR(grossProfit)}
        </span>
        <span className="text-[10px] text-brand-primary/80">Net trading profit</span>
      </div>
    </div>
  );
};

export default LedgerSummary;
