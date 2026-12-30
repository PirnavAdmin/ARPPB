import React, { useState } from 'react';
import { Store, ArrowRight, ArrowLeft, CheckCircle2, MapPin, CreditCard, Receipt } from 'lucide-react';
import { useAuth } from '../../hooks/useAuth';

const BUSINESS_TYPES = [
  'Supermarket',
  'Grocery Store',
  'Agricultural Store',
  'Fertilizer Store',
  'General Store',
  'Wholesale Store',
  'Retail Store',
  'Others',
];

export default function PosStoreSetup({ onCreateStore, submitting = false, error = '' }) {
  const { user } = useAuth();
  const [step, setStep] = useState(1);
  const [form, setForm] = useState({
    storeName: '',
    businessName: '',
    ownerName: user?.fullName || '',
    businessType: 'Retail Store',
    mobile: user?.mobile || user?.contactNumber || '',
    email: user?.email || '',
    gstin: '',
    businessRegNo: '',
    address: '',
    city: '',
    district: '',
    state: '',
    pincode: '',
    country: 'India',
    enableCash: true,
    enableUpi: false,
    enableCard: false,
    upiId: '',
    invoicePrefix: 'POS',
    receiptSize: '80mm',
    taxMode: 'Inclusive',
    lowStockThreshold: '10',
    receiptFooter: 'Thank you for shopping with us!',
  });

  const update = (key, value) => setForm((prev) => ({ ...prev, [key]: value }));

  const canProceedStep1 = form.storeName.trim() && form.ownerName.trim() && form.mobile.trim();
  const canProceedStep2 = form.city.trim() && form.state.trim() && form.pincode.trim();

  const handleSubmit = (e) => {
    e.preventDefault();
    if (typeof onCreateStore === 'function') {
      onCreateStore(form);
    }
  };

  return (
    <div className="min-h-screen bg-[#F5F7F6] flex flex-col items-center justify-center p-4 sm:p-6">
      <div className="w-full max-w-2xl bg-white border border-[#E2E8F0] rounded-2xl shadow-sm overflow-hidden">
        <div className="bg-[#103D25] px-6 py-5 text-white flex items-center gap-3">
          <div className="w-10 h-10 rounded-xl bg-[#087A35] flex items-center justify-center shrink-0">
            <Store className="w-5 h-5" />
          </div>
          <div>
            <h1 className="text-lg font-bold leading-tight">Set Up Your Store</h1>
            <p className="text-xs text-[#D1FAE5]">
              Start managing your products, inventory, billing and sales.
            </p>
          </div>
        </div>

        <div className="px-6 pt-4 pb-2 flex items-center gap-2 border-b border-[#E2E8F0] text-xs font-semibold">
          {[
            { id: 1, label: 'Business Info', icon: Store },
            { id: 2, label: 'Address', icon: MapPin },
            { id: 3, label: 'Payments', icon: CreditCard },
            { id: 4, label: 'Billing', icon: Receipt },
          ].map(({ id, label, icon: Icon }) => (
            <button
              key={id}
              type="button"
              onClick={() => setStep(id)}
              className={`flex items-center gap-1.5 px-3 py-1.5 rounded-lg transition-colors cursor-pointer ${
                step === id
                  ? 'bg-[#EAF7EE] text-[#087A35]'
                  : 'text-[#64748B] hover:bg-[#F8FAFC]'
              }`}
            >
              <Icon className="w-3.5 h-3.5" />
              <span className="hidden sm:inline">{label}</span>
            </button>
          ))}
        </div>

        <form onSubmit={handleSubmit} className="p-6 space-y-4">
          {error && (
            <div className="rounded-xl border border-red-200 bg-red-50 px-4 py-3 text-xs text-red-700 font-medium">
              {error}
            </div>
          )}

          {step === 1 && (
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Store Name *</label>
                <input
                  required
                  value={form.storeName}
                  onChange={(e) => update('storeName', e.target.value)}
                  placeholder="e.g. AgriConnect Fresh Mart"
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Business Name</label>
                <input
                  value={form.businessName}
                  onChange={(e) => update('businessName', e.target.value)}
                  placeholder="Optional legal name"
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Owner Name *</label>
                <input
                  required
                  value={form.ownerName}
                  onChange={(e) => update('ownerName', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Business Type</label>
                <select
                  value={form.businessType}
                  onChange={(e) => update('businessType', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm bg-white focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                >
                  {BUSINESS_TYPES.map((t) => (
                    <option key={t} value={t}>{t}</option>
                  ))}
                </select>
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Mobile Number *</label>
                <input
                  required
                  value={form.mobile}
                  onChange={(e) => update('mobile', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Email</label>
                <input
                  type="email"
                  value={form.email}
                  onChange={(e) => update('email', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">GSTIN (optional)</label>
                <input
                  value={form.gstin}
                  onChange={(e) => update('gstin', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Business Reg. No (optional)</label>
                <input
                  value={form.businessRegNo}
                  onChange={(e) => update('businessRegNo', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
            </div>
          )}

          {step === 2 && (
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
              <div className="sm:col-span-2">
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Street / Door No.</label>
                <input
                  value={form.address}
                  onChange={(e) => update('address', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Village / City *</label>
                <input
                  required
                  value={form.city}
                  onChange={(e) => update('city', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">District</label>
                <input
                  value={form.district}
                  onChange={(e) => update('district', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">State *</label>
                <input
                  required
                  value={form.state}
                  onChange={(e) => update('state', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Pincode *</label>
                <input
                  required
                  value={form.pincode}
                  onChange={(e) => update('pincode', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
            </div>
          )}

          {step === 3 && (
            <div className="space-y-4">
              <div className="flex flex-wrap gap-4 text-sm text-[#17231B]">
                <label className="inline-flex items-center gap-2 cursor-pointer">
                  <input type="checkbox" checked={form.enableCash} onChange={(e) => update('enableCash', e.target.checked)} />
                  <span>Enable Cash</span>
                </label>
                <label className="inline-flex items-center gap-2 cursor-pointer">
                  <input type="checkbox" checked={form.enableUpi} onChange={(e) => update('enableUpi', e.target.checked)} />
                  <span>Enable UPI</span>
                </label>
                <label className="inline-flex items-center gap-2 cursor-pointer">
                  <input type="checkbox" checked={form.enableCard} onChange={(e) => update('enableCard', e.target.checked)} />
                  <span>Enable Card Terminal</span>
                </label>
              </div>
              {form.enableUpi && (
                <div>
                  <label className="block text-xs font-semibold text-[#17231B] mb-1">UPI ID</label>
                  <input
                    value={form.upiId}
                    onChange={(e) => update('upiId', e.target.value)}
                    placeholder="yourstore@upi"
                    className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                  />
                </div>
              )}
            </div>
          )}

          {step === 4 && (
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Invoice Prefix</label>
                <input
                  value={form.invoicePrefix}
                  onChange={(e) => update('invoicePrefix', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Receipt Size</label>
                <select
                  value={form.receiptSize}
                  onChange={(e) => update('receiptSize', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm bg-white focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                >
                  <option value="58mm">58mm Thermal</option>
                  <option value="80mm">80mm Thermal</option>
                  <option value="A4">A4 Invoice</option>
                </select>
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Tax Mode</label>
                <select
                  value={form.taxMode}
                  onChange={(e) => update('taxMode', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm bg-white focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                >
                  <option value="Inclusive">Tax Inclusive</option>
                  <option value="Exclusive">Tax Exclusive</option>
                </select>
              </div>
              <div>
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Low Stock Threshold</label>
                <input
                  type="number"
                  min="0"
                  value={form.lowStockThreshold}
                  onChange={(e) => update('lowStockThreshold', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
              <div className="sm:col-span-2">
                <label className="block text-xs font-semibold text-[#17231B] mb-1">Receipt Footer Message</label>
                <input
                  value={form.receiptFooter}
                  onChange={(e) => update('receiptFooter', e.target.value)}
                  className="w-full h-10 px-3 rounded-xl border border-[#CBD5E1] text-sm focus:outline-none focus:ring-2 focus:ring-[#087A35]/30"
                />
              </div>
            </div>
          )}

          <div className="flex items-center justify-between pt-4 border-t border-[#E2E8F0]">
            <div className="flex items-center gap-2">
              {step > 1 ? (
                <button
                  type="button"
                  onClick={() => setStep((s) => s - 1)}
                  className="inline-flex items-center gap-1.5 px-4 py-2 text-xs font-bold rounded-xl border border-[#CBD5E1] text-[#334155] hover:bg-[#F1F5F9] cursor-pointer"
                >
                  <ArrowLeft className="w-3.5 h-3.5" />
                  <span>Back</span>
                </button>
              ) : (
                <a
                  href="/customer/profile"
                  className="inline-flex items-center gap-1.5 px-4 py-2 text-xs font-bold rounded-xl border border-[#CBD5E1] text-[#334155] hover:bg-[#F1F5F9]"
                >
                  <ArrowLeft className="w-3.5 h-3.5" />
                  <span>Back to Profile</span>
                </a>
              )}
            </div>

            {step < 4 ? (
              <button
                type="button"
                disabled={(step === 1 && !canProceedStep1) || (step === 2 && !canProceedStep2)}
                onClick={() => setStep((s) => s + 1)}
                className="inline-flex items-center gap-1.5 px-5 py-2 text-xs font-bold rounded-xl bg-[#087A35] text-white hover:bg-[#103D25] disabled:opacity-50 cursor-pointer"
              >
                <span>Next</span>
                <ArrowRight className="w-3.5 h-3.5" />
              </button>
            ) : (
              <button
                type="submit"
                disabled={submitting}
                className="inline-flex items-center gap-1.5 px-5 py-2 text-xs font-bold rounded-xl bg-[#087A35] text-white hover:bg-[#103D25] disabled:opacity-50 cursor-pointer"
              >
                <CheckCircle2 className="w-3.5 h-3.5" />
                <span>{submitting ? 'Creating Store...' : 'Create Store'}</span>
              </button>
            )}
          </div>
        </form>
      </div>
    </div>
  );
}
