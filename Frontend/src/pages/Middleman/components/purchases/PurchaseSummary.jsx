import React from 'react';
import { Info } from 'lucide-react';
import { formatINR } from '../../../../utils/middleman/formatters';

export const PurchaseSummary = ({
  subtotal = 0,
  rate = 0,
  unit = 'Quintal',
}) => {
  const farmerPayable = Number(subtotal) || 0;
  const unitRate = Number(rate) || 0;

  return (
    <div className="p-4 sm:p-5 rounded-2xl bg-teal-50/50 border border-teal-100 space-y-3">
      <div className="flex items-center justify-between pb-2 border-b border-teal-100/80">
        <span className="text-xs font-bold text-[#0F766E] uppercase tracking-wider">
          Purchase &amp; Farmer Payment Summary
        </span>
        <span className="text-[11px] text-[#64748B]">Produce Value Breakdown</span>
      </div>

      <div className="space-y-2 text-xs">
        <div className="flex justify-between text-[#64748B]">
          <span>Product Subtotal (Qty &times; Rate per {unit}):</span>
          <span className="font-semibold text-[#1F2937]">{formatINR(farmerPayable)}</span>
        </div>

        <div className="flex justify-between items-center p-2.5 rounded-xl bg-emerald-50/80 border border-emerald-200/70">
          <div>
            <span className="font-bold text-emerald-900">Farmer Payable Amount:</span>
            <span className="block text-[10px] text-emerald-700">
              Agricultural produce value only (Purchased Quantity &times; Price per Unit)
            </span>
          </div>
          <span className="text-base font-black text-emerald-700">{formatINR(farmerPayable)}</span>
        </div>

        <div className="flex justify-between text-xs text-[#0F766E] font-medium pt-0.5">
          <span>Effective Purchase Rate per {unit}:</span>
          <span className="font-bold">{formatINR(unitRate, true)}</span>
        </div>
      </div>

      <div className="flex items-start gap-2 p-2.5 rounded-xl bg-white/80 border border-teal-100 text-[11px] text-[#64748B] mt-2">
        <Info className="w-3.5 h-3.5 text-[#0F766E] flex-shrink-0 mt-0.5" />
        <p className="leading-snug">
          Farmer payable and Middleman inventory are recorded strictly for the <span className="font-semibold text-[#1F2937]">Product Subtotal</span>.
        </p>
      </div>
    </div>
  );
};

export default PurchaseSummary;
