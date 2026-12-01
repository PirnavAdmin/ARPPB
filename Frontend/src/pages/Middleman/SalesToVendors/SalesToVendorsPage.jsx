import React, { useState } from 'react';
import { useNavigate } from 'react-router-dom';
import { History, CheckCircle2, ArrowRight } from 'lucide-react';
import { useMiddleman } from '../../../context/middleman';
import { MiddlemanPageHeader } from '../components/layout/MiddlemanPageHeader';
import { VendorSalesForm } from '../components/sales/VendorSalesForm';
import { formatINR } from '../../../utils/middleman/formatters';

export const SalesToVendorsPage = () => {
  const navigate = useNavigate();
  const { vendors, inventory, createVendorSale } = useMiddleman();

  const [submittedTxn, setSubmittedTxn] = useState(null);

  const handleSubmit = async (payload) => {
    const created = await createVendorSale(payload, false);
    setSubmittedTxn(created);
  };

  const handleSaveDraft = async (payload) => {
    const created = await createVendorSale(payload, true);
    setSubmittedTxn(created);
  };

  return (
    <div className="space-y-6">
      <MiddlemanPageHeader
        title="Sales to Vendors"
        subtitle="Dispatch bulk produce to mills, wholesalers, and food processing units."
        actions={
          <button
            type="button"
            onClick={() => navigate('/middleman/sales-history', { state: { activeTab: 'vendor' } })}
            className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-semibold border border-brand-border bg-white hover:bg-slate-50 text-[#1F2937] shadow-2xs transition-all cursor-pointer"
          >
            <History className="w-3.5 h-3.5 text-brand-primary" />
            <span>Sales History</span>
          </button>
        }
      />

      <VendorSalesForm
        vendors={vendors}
        inventory={inventory}
        onSubmit={handleSubmit}
        onSaveDraft={handleSaveDraft}
      />

      {submittedTxn && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn">
          <div className="w-full max-w-md bg-white rounded-2xl shadow-2xl border border-brand-border p-6 space-y-4">
            <div className="w-12 h-12 rounded-2xl bg-teal-50 text-brand-primary flex items-center justify-center mx-auto shadow-xs">
              <CheckCircle2 className="w-6 h-6" />
            </div>

            <div className="text-center">
              <h3 className="text-base font-bold text-[#1F2937]">
                {submittedTxn.otpStatus === 'Draft' ? 'Sale Draft Saved' : 'Vendor Sale Request Created!'}
              </h3>
              <p className="text-xs text-brand-muted mt-1">
                Transaction ID: <span className="font-mono font-bold text-brand-primary">{submittedTxn.saleId}</span>
              </p>
            </div>

            <div className="p-3.5 bg-slate-50 rounded-xl space-y-1.5 text-xs">
              <div className="flex justify-between text-brand-muted">
                <span>Vendor:</span>
                <span className="font-semibold text-[#1F2937]">{submittedTxn.businessName}</span>
              </div>
              <div className="flex justify-between text-brand-muted">
                <span>Quantity:</span>
                <span className="font-semibold text-[#1F2937]">{submittedTxn.quantity} {submittedTxn.unit} {submittedTxn.cropName}</span>
              </div>
              <div className="flex justify-between text-brand-muted">
                <span>Invoice Total:</span>
                <span className="font-bold text-brand-primary">{formatINR(submittedTxn.totalAmount)}</span>
              </div>
              <div className="flex justify-between text-brand-muted">
                <span>OTP Status:</span>
                <span className="font-bold text-brand-warning">{submittedTxn.otpStatus}</span>
              </div>
            </div>

            <p className="text-[11px] text-brand-muted text-center leading-relaxed">
              {submittedTxn.otpStatus === 'Draft'
                ? 'Draft saved. You can reopen and finalize later.'
                : 'A confirmation request has been created. Upon vendor OTP authorization, inventory will be deducted automatically.'}
            </p>

            <div className="flex items-center justify-between gap-3 pt-2">
              <button
                type="button"
                onClick={() => setSubmittedTxn(null)}
                className="w-1/2 py-2 rounded-xl text-xs font-semibold border border-brand-border hover:bg-slate-50 text-[#1F2937] cursor-pointer"
              >
                Create Another
              </button>

              <button
                type="button"
                onClick={() => navigate('/middleman/confirmations')}
                className="w-1/2 inline-flex items-center justify-center gap-1.5 py-2 rounded-xl text-xs font-bold bg-brand-primary text-white hover:bg-brand-primary-dark shadow-xs cursor-pointer"
              >
                <span>Confirmations</span>
                <ArrowRight className="w-3.5 h-3.5" />
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};

export default SalesToVendorsPage;
