import { useState, useRef, lazy, Suspense, useEffect } from 'react';
import { Loader2, MapPin } from 'lucide-react';
import { CustomerModal } from './CustomerModal';
import { INDIAN_STATES } from '../../../utils/constants';

const AddressLocationPicker = lazy(() => import('./AddressLocationPicker'));

const EMPTY_ADDRESS = {
  label: '',
  recipientName: '',
  contactNumber: '',
  addressLine: '',
  district: '',
  state: '',
  pinCode: '',
  latitude: null,
  longitude: null,
  isDefault: false,
};

function validateAddressForm(form) {
  const errs = {};
  if (!String(form.label || '').trim()) errs.label = 'Address label is required.';
  if (!String(form.recipientName || '').trim()) errs.recipientName = 'Recipient name is required.';
  const digits = String(form.contactNumber || '').replace(/\D/g, '');
  if (!/^[6-9]\d{9}$/.test(digits)) {
    errs.contactNumber = 'Enter a valid 10-digit Indian mobile number.';
  }
  if (!String(form.addressLine || '').trim()) errs.addressLine = 'Street/warehouse address is required.';
  if (!String(form.district || '').trim()) errs.district = 'District is required.';
  if (!String(form.state || '').trim()) errs.state = 'State is required.';
  if (!/^\d{6}$/.test(String(form.pinCode || '').trim())) {
    errs.pinCode = 'Enter a valid 6-digit PIN code.';
  }
  return errs;
}

export function AddDeliveryAddressModal({
  isOpen,
  onClose,
  defaultRecipientName = '',
  defaultContactNumber = '',
  onSave,
}) {
  const [addrForm, setAddrForm] = useState(EMPTY_ADDRESS);
  const [addrErrors, setAddrErrors] = useState({});
  const [isAddrPinLoading, setIsAddrPinLoading] = useState(false);
  const [addrPinStatus, setAddrPinStatus] = useState(null);
  const [isSaving, setIsSaving] = useState(false);
  const addrPinAbortRef = useRef(null);

  useEffect(() => {
    if (isOpen) {
      setAddrForm({
        ...EMPTY_ADDRESS,
        recipientName: defaultRecipientName || '',
        contactNumber: defaultContactNumber || '',
      });
      setAddrErrors({});
      setAddrPinStatus(null);
      setIsAddrPinLoading(false);
      setIsSaving(false);
    }
    return () => {
      if (addrPinAbortRef.current) {
        addrPinAbortRef.current.abort();
        addrPinAbortRef.current = null;
      }
    };
  }, [isOpen, defaultRecipientName, defaultContactNumber]);

  const handlePinChange = async (rawPin) => {
    const cleanPin = rawPin.replace(/\D/g, '').slice(0, 6);
    setAddrForm((p) => ({ ...p, pinCode: cleanPin }));
    setAddrPinStatus(null);
    if (cleanPin.length !== 6) return;

    if (addrPinAbortRef.current) {
      addrPinAbortRef.current.abort();
    }
    const controller = new AbortController();
    addrPinAbortRef.current = controller;
    setIsAddrPinLoading(true);
    try {
      const res = await fetch(`https://api.postalpincode.in/pincode/${cleanPin}`, {
        signal: controller.signal,
      });
      const json = await res.json();
      const postOffice = Array.isArray(json) && json[0]?.Status === 'Success' ? json[0]?.PostOffice?.[0] : null;
      if (postOffice) {
        const district = postOffice.District || '';
        const state = postOffice.State || '';
        setAddrForm((p) => ({
          ...p,
          district: district || p.district,
          state: state || p.state,
        }));
        setAddrErrors((errs) => {
          const next = { ...errs };
          delete next.pinCode;
          if (district) delete next.district;
          if (state) delete next.state;
          return next;
        });
        setAddrPinStatus({
          type: 'success',
          message: `Detected: ${district}, ${state}`,
        });
      }
    } catch (err) {
      if (err?.name !== 'AbortError') {
        setAddrPinStatus({
          type: 'error',
          message: 'Could not auto-detect district/state for this PIN.',
        });
      }
    } finally {
      setIsAddrPinLoading(false);
    }
  };

  const handleSubmit = async (e) => {
    e.preventDefault();
    const errs = validateAddressForm(addrForm);
    if (Object.keys(errs).length > 0) {
      setAddrErrors(errs);
      return;
    }

    const payload = {
      ...addrForm,
      label: addrForm.label.trim(),
      recipientName: addrForm.recipientName.trim(),
      contactNumber: addrForm.contactNumber.replace(/\D/g, ''),
      addressLine: addrForm.addressLine.trim(),
      district: addrForm.district.trim(),
      state: addrForm.state.trim(),
      pinCode: addrForm.pinCode.trim(),
      latitude:
        addrForm.latitude !== null && addrForm.latitude !== undefined && addrForm.latitude !== ''
          ? Number(addrForm.latitude)
          : null,
      longitude:
        addrForm.longitude !== null && addrForm.longitude !== undefined && addrForm.longitude !== ''
          ? Number(addrForm.longitude)
          : null,
    };

    setIsSaving(true);
    try {
      await onSave(payload);
      onClose();
    } catch {
      // Error toast is displayed by context action
    } finally {
      setIsSaving(false);
    }
  };

  return (
    <CustomerModal
      isOpen={isOpen}
      onClose={onClose}
      title="Add New Delivery Address"
      subtitle="Add a delivery destination for your purchase orders."
      size="md"
    >
      <form onSubmit={handleSubmit} className="space-y-3 text-xs">
        <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
          <div>
            <label className="block font-semibold text-[#0F172A] mb-1">Address Label *</label>
            <input
              type="text"
              value={addrForm.label}
              onChange={(e) => {
                setAddrForm((p) => ({ ...p, label: e.target.value }));
                setAddrErrors((errs) => ({ ...errs, label: undefined }));
              }}
              placeholder="e.g., Main Warehouse, Retail Shop"
              className="w-full px-3 py-2 text-xs rounded-lg border border-[#E2E8F0] bg-white text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]"
            />
            {addrErrors.label && <p className="text-[11px] text-[#DC2626] mt-0.5">{addrErrors.label}</p>}
          </div>
          <div>
            <label className="block font-semibold text-[#0F172A] mb-1">Recipient Name *</label>
            <input
              type="text"
              value={addrForm.recipientName}
              onChange={(e) => {
                setAddrForm((p) => ({ ...p, recipientName: e.target.value }));
                setAddrErrors((errs) => ({ ...errs, recipientName: undefined }));
              }}
              placeholder="Receiver's full name"
              className="w-full px-3 py-2 text-xs rounded-lg border border-[#E2E8F0] bg-white text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]"
            />
            {addrErrors.recipientName && (
              <p className="text-[11px] text-[#DC2626] mt-0.5">{addrErrors.recipientName}</p>
            )}
          </div>
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
          <div>
            <label className="block font-semibold text-[#0F172A] mb-1">Contact Number *</label>
            <input
              type="tel"
              value={addrForm.contactNumber}
              onChange={(e) => {
                setAddrForm((p) => ({ ...p, contactNumber: e.target.value.replace(/\D/g, '').slice(0, 10) }));
                setAddrErrors((errs) => ({ ...errs, contactNumber: undefined }));
              }}
              placeholder="10-digit mobile number"
              className="w-full px-3 py-2 text-xs font-mono rounded-lg border border-[#E2E8F0] bg-white text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]"
            />
            {addrErrors.contactNumber && (
              <p className="text-[11px] text-[#DC2626] mt-0.5">{addrErrors.contactNumber}</p>
            )}
          </div>
          <div>
            <label className="block font-semibold text-[#0F172A] mb-1">PIN Code *</label>
            <div className="relative">
              <input
                type="text"
                inputMode="numeric"
                maxLength={6}
                value={addrForm.pinCode}
                onChange={(e) => handlePinChange(e.target.value)}
                placeholder="Enter 6-digit PIN code"
                className="w-full px-3 py-2 text-xs font-mono rounded-lg border border-[#E2E8F0] bg-white text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]"
              />
              {isAddrPinLoading && (
                <div className="absolute right-2.5 top-1/2 -translate-y-1/2 pointer-events-none">
                  <Loader2 className="w-3.5 h-3.5 text-[#0F766E] animate-spin" />
                </div>
              )}
            </div>
            {addrPinStatus && (
              <p
                className={`text-[11px] font-medium mt-1 ${
                  addrPinStatus.type === 'success' ? 'text-[#0F766E]' : 'text-[#DC2626]'
                }`}
              >
                {addrPinStatus.message}
              </p>
            )}
            {addrErrors.pinCode && !addrPinStatus && (
              <p className="text-[11px] text-[#DC2626] mt-0.5">{addrErrors.pinCode}</p>
            )}
          </div>
        </div>

        <div>
          <label className="block font-semibold text-[#0F172A] mb-1">
            Full Street / Warehouse Address *
          </label>
          <input
            type="text"
            value={addrForm.addressLine}
            onChange={(e) => {
              setAddrForm((p) => ({ ...p, addressLine: e.target.value }));
              setAddrErrors((errs) => ({ ...errs, addressLine: undefined }));
            }}
            placeholder="Plot number, market yard, street landmark..."
            className="w-full px-3 py-2 text-xs rounded-lg border border-[#E2E8F0] bg-white text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]"
          />
          {addrErrors.addressLine && (
            <p className="text-[11px] text-[#DC2626] mt-0.5">{addrErrors.addressLine}</p>
          )}
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 gap-3">
          <div>
            <label className="block font-semibold text-[#0F172A] mb-1">District *</label>
            <input
              type="text"
              value={addrForm.district}
              onChange={(e) => {
                setAddrForm((p) => ({ ...p, district: e.target.value }));
                setAddrErrors((errs) => ({ ...errs, district: undefined }));
              }}
              placeholder="District (auto-filled from PIN)"
              className="w-full px-3 py-2 text-xs rounded-lg border border-[#E2E8F0] bg-white text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]"
            />
            {addrErrors.district && (
              <p className="text-[11px] text-[#DC2626] mt-0.5">{addrErrors.district}</p>
            )}
          </div>
          <div>
            <label className="block font-semibold text-[#0F172A] mb-1">State *</label>
            <select
              value={addrForm.state}
              onChange={(e) => {
                setAddrForm((p) => ({ ...p, state: e.target.value }));
                setAddrErrors((errs) => ({ ...errs, state: undefined }));
              }}
              className="w-full px-3 py-2 text-xs rounded-lg border border-[#E2E8F0] bg-white text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]"
            >
              <option value="">Select State</option>
              {Array.from(new Set([...INDIAN_STATES, addrForm.state].filter(Boolean))).map((st) => (
                <option key={st} value={st}>
                  {st}
                </option>
              ))}
            </select>
            {addrErrors.state && <p className="text-[11px] text-[#DC2626] mt-0.5">{addrErrors.state}</p>}
          </div>
        </div>

        <Suspense
          fallback={
            <div className="h-[220px] rounded-xl border border-[#E2E8F0] bg-[#F8FAFC] flex items-center justify-center gap-2 text-xs text-[#64748B]">
              <Loader2 className="w-4 h-4 animate-spin text-[#0F766E]" />
              <span>Loading interactive map...</span>
            </div>
          }
        >
          <AddressLocationPicker
            latitude={addrForm.latitude}
            longitude={addrForm.longitude}
            onChange={(lat, lng, resolved) => {
              setAddrForm((p) => ({
                ...p,
                latitude: lat,
                longitude: lng,
                ...(resolved?.pinCode ? { pinCode: resolved.pinCode } : {}),
                ...(resolved?.district || resolved?.city
                  ? { district: resolved.district || resolved.city }
                  : {}),
                ...(resolved?.state ? { state: resolved.state } : {}),
                ...(resolved?.address ? { addressLine: resolved.address } : {}),
              }));
              if (resolved) {
                setAddrErrors((errs) => {
                  const next = { ...errs };
                  if (resolved.pinCode) delete next.pinCode;
                  if (resolved.district || resolved.city) delete next.district;
                  if (resolved.state) delete next.state;
                  if (resolved.address) delete next.addressLine;
                  return next;
                });
              }
            }}
          />
        </Suspense>

        <label className="flex items-center gap-2 pt-1 cursor-pointer select-none">
          <input
            type="checkbox"
            checked={addrForm.isDefault}
            onChange={(e) => setAddrForm((p) => ({ ...p, isDefault: e.target.checked }))}
            className="w-3.5 h-3.5 rounded border-[#CBD5E1] text-[#0F766E] focus:ring-[#0F766E]"
          />
          <span className="font-medium text-[#0F172A]">Set as default delivery address</span>
        </label>

        <div className="flex items-center justify-end gap-2 pt-3 border-t border-[#E2E8F0]">
          <button
            type="button"
            onClick={onClose}
            className="px-4 py-2 rounded-xl text-xs font-semibold border border-[#E2E8F0] bg-white text-[#475569] hover:bg-[#F8FAFC] cursor-pointer"
          >
            Cancel
          </button>
          <button
            type="submit"
            disabled={isSaving}
            className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-60 cursor-pointer"
          >
            {isSaving ? <Loader2 className="w-3.5 h-3.5 animate-spin" /> : <MapPin className="w-3.5 h-3.5" />}
            <span>{isSaving ? 'Saving...' : 'Save Address'}</span>
          </button>
        </div>
      </form>
    </CustomerModal>
  );
}
