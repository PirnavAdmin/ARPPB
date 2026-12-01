import React from 'react';
import { X, Phone, Mail, MapPin, Edit2 } from 'lucide-react';
import { StatusBadge } from '../common/StatusBadge';
import { formatINR, formatIndianNumber } from '../../../../utils/middleman/formatters';

export const FarmerDetails = ({
  farmer,
  onClose,
  onEdit,
}) => {
  if (!farmer) return null;

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn">
      <div className="w-full max-w-xl bg-white rounded-2xl shadow-2xl border border-brand-border p-6 space-y-4 max-h-[90vh] overflow-y-auto">
        {/* Header */}
        <div className="flex items-center justify-between pb-3 border-b border-brand-border">
          <div>
            <div className="flex items-center gap-2">
              <h3 className="text-base sm:text-lg font-bold text-[#1F2937]">{farmer.name}</h3>
              <StatusBadge status={farmer.status || 'Active'} size="sm" />
            </div>
            <p className="text-xs font-mono text-brand-primary">{farmer.farmerId}</p>
          </div>

          <button
            type="button"
            onClick={onClose}
            className="text-[#94A3B8] hover:text-[#1F2937] cursor-pointer"
          >
            <X className="w-5 h-5" />
          </button>
        </div>

        {/* Financial & Metric Snapshot Cards */}
        <div className="grid grid-cols-2 sm:grid-cols-5 gap-2.5">
          <div className="p-3 bg-teal-50/50 rounded-xl border border-teal-100">
            <span className="text-[11px] text-brand-primary font-medium block">Total Transactions</span>
            <span className="text-sm font-bold text-[#1F2937]">{farmer.totalPurchases || 0}</span>
          </div>

          <div className="p-3 bg-teal-50/50 rounded-xl border border-teal-100">
            <span className="text-[11px] text-brand-primary font-medium block">Total Purchased</span>
            <span className="text-sm font-bold text-[#1F2937]">
              {formatIndianNumber(farmer.totalQuantityPurchased || 0)} Qtl
            </span>
          </div>

          <div className="p-3 bg-teal-50/50 rounded-xl border border-teal-100">
            <span className="text-[11px] text-brand-primary font-medium block">Total Value</span>
            <span className="text-sm font-bold text-[#1F2937]">
              {formatINR(farmer.totalPurchaseValue || 0)}
            </span>
          </div>

          <div className="p-3 bg-emerald-50/60 rounded-xl border border-emerald-200">
            <span className="text-[11px] text-emerald-700 font-medium block">Total Paid</span>
            <span className="text-sm font-bold text-emerald-700">
              {formatINR(farmer.totalPaid || Math.max(0, (Number(farmer.totalPurchaseValue) || 0) - (Number(farmer.outstandingPayables) || 0)))}
            </span>
          </div>

          <div className="p-3 bg-amber-50/60 rounded-xl border border-amber-200">
            <span className="text-[11px] text-brand-warning font-medium block">Payables Due</span>
            <span className="text-sm font-bold text-brand-warning">
              {formatINR(farmer.outstandingPayables || 0)}
            </span>
          </div>
        </div>

        {/* Transaction Payment Status Breakdown Pills */}
        {(farmer.unpaidCount !== undefined || farmer.partiallyPaidCount !== undefined || farmer.paidCount !== undefined) && (
          <div className="flex flex-wrap items-center gap-2 px-3 py-2 bg-slate-50 rounded-xl border border-brand-border text-xs">
            <span className="font-semibold text-brand-muted">Payment Status Summary:</span>
            <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-rose-50 text-rose-700 border border-rose-200">
              Unpaid: {farmer.unpaidCount || 0}
            </span>
            <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-amber-50 text-amber-700 border border-amber-200">
              Partially Paid: {farmer.partiallyPaidCount || 0}
            </span>
            <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-emerald-50 text-emerald-700 border border-emerald-200">
              Paid: {farmer.paidCount || 0}
            </span>
          </div>
        )}

        {/* Contact & Address Details */}
        <div className="grid grid-cols-1 sm:grid-cols-2 gap-4 text-xs">
          <div className="space-y-2">
            <h4 className="font-bold text-[#1F2937] text-xs uppercase tracking-wider text-brand-muted">
              Contact Details
            </h4>
            <div className="p-3 bg-slate-50 rounded-xl space-y-2">
              <div className="flex items-center gap-2">
                <Phone className="w-4 h-4 text-brand-primary" />
                <span className="font-semibold">{farmer.mobile}</span>
              </div>
              <div className="flex items-center gap-2">
                <Mail className="w-4 h-4 text-brand-muted" />
                <span>{farmer.email || 'No email provided'}</span>
              </div>
            </div>
          </div>

          <div className="space-y-2">
            <h4 className="font-bold text-[#1F2937] text-xs uppercase tracking-wider text-brand-muted">
              Location &amp; Address
            </h4>
            <div className="p-3 bg-slate-50 rounded-xl space-y-1">
              <div className="flex items-start gap-2">
                <MapPin className="w-4 h-4 text-brand-primary mt-0.5 flex-shrink-0" />
                <div>
                  <p className="font-semibold text-[#1F2937]">
                    {farmer.village}, {farmer.mandal ? `${farmer.mandal} Mandal, ` : ''}{farmer.district}
                  </p>
                  <p className="text-brand-muted">{farmer.state} - {farmer.pinCode}</p>
                  {farmer.completeAddress && (
                    <p className="text-[11px] text-brand-muted mt-1">{farmer.completeAddress}</p>
                  )}
                </div>
              </div>
            </div>
          </div>
        </div>

        {/* Crops Cultivated */}
        <div className="space-y-1.5">
          <h4 className="font-bold text-xs uppercase tracking-wider text-brand-muted">Available Crops Cultivated</h4>
          <div className="flex flex-wrap gap-1.5">
            {farmer.crops?.map((c) => (
              <span
                key={c}
                className="px-2.5 py-1 text-xs font-semibold rounded-lg bg-teal-50 text-brand-primary border border-teal-100"
              >
                {c}
              </span>
            ))}
          </div>
        </div>

        {/* Notes */}
        {farmer.notes && (
          <div className="p-3 rounded-xl bg-slate-50 border border-brand-border text-xs">
            <span className="font-semibold text-brand-muted block mb-0.5">Notes &amp; Observations:</span>
            <p className="text-[#1F2937] leading-relaxed">{farmer.notes}</p>
          </div>
        )}

        {/* Footer Actions */}
        <div className="flex items-center justify-between pt-3 border-t border-brand-border">
          <button
            type="button"
            onClick={() => onEdit(farmer)}
            className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl text-xs font-semibold bg-brand-primary text-white hover:bg-brand-primary-dark cursor-pointer"
          >
            <Edit2 className="w-3.5 h-3.5" />
            <span>Edit Profile</span>
          </button>

          <button
            type="button"
            onClick={onClose}
            className="px-4 py-2 rounded-xl text-xs font-semibold border border-brand-border hover:bg-slate-50 text-[#1F2937] cursor-pointer"
          >
            Close
          </button>
        </div>
      </div>
    </div>
  );
};

export default FarmerDetails;
