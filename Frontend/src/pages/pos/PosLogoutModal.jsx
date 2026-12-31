import { useEffect } from 'react';
import { LogOut, AlertTriangle, Loader2, X, Info } from 'lucide-react';
import { formatCurrency } from '../../utils/formatCurrency';

export default function PosLogoutModal({
  open,
  cartCount = 0,
  cartTotal = 0,
  loggingOut = false,
  onCancel,
  onConfirm,
}) {
  useEffect(() => {
    if (!open) return undefined;
    const handleKey = (e) => {
      if (e.key === 'Escape' && !loggingOut) {
        onCancel?.();
      }
    };
    document.addEventListener('keydown', handleKey);
    return () => document.removeEventListener('keydown', handleKey);
  }, [open, loggingOut, onCancel]);

  if (!open) return null;

  return (
    <div
      className="fixed inset-0 z-[70] bg-black/55 backdrop-blur-xs flex items-center justify-center p-4"
      role="dialog"
      aria-modal="true"
      aria-labelledby="pos-logout-title"
      onClick={(e) => {
        if (e.target === e.currentTarget && !loggingOut) onCancel?.();
      }}
    >
      <div className="w-full max-w-md bg-white rounded-2xl border border-[#E3EBD6] shadow-2xl overflow-hidden arppb-modal-in">
        {/* Header */}
        <div className="px-5 pt-5 pb-3 flex items-start justify-between gap-3">
          <div className="flex items-center gap-3">
            <div className="w-10 h-10 rounded-xl bg-red-50 border border-red-200 flex items-center justify-center text-red-600 shrink-0">
              <LogOut className="w-5 h-5" />
            </div>
            <div>
              <h2 id="pos-logout-title" className="text-base font-extrabold text-[#112E32]">
                Logout from POS?
              </h2>
              <p className="text-xs text-[#415B60] mt-0.5">
                Are you sure you want to logout from your POS account?
              </p>
            </div>
          </div>
          <button
            type="button"
            disabled={loggingOut}
            onClick={onCancel}
            aria-label="Close logout confirmation"
            className="p-1.5 rounded-lg text-[#64748B] hover:bg-[#F4F7F4] cursor-pointer disabled:opacity-50"
          >
            <X className="w-4 h-4" />
          </button>
        </div>

        {/* Warnings & Shared Session Info */}
        <div className="px-5 pb-4 space-y-2.5">
          {cartCount > 0 && (
            <div className="p-3 rounded-xl bg-amber-50 border border-amber-200 flex items-start gap-2.5 text-xs text-amber-900">
              <AlertTriangle className="w-4 h-4 text-amber-600 shrink-0 mt-0.5" />
              <div>
                <div className="font-bold">Unsaved billing cart ({cartCount} {cartCount === 1 ? 'item' : 'items'})</div>
                <div className="mt-0.5">
                  You have an active bill totaling <strong>{formatCurrency(cartTotal)}</strong>. Logging out will discard these unsaved items.
                </div>
              </div>
            </div>
          )}

          <div className="p-3 rounded-xl bg-[#F4F7F4] border border-[#E3EBD6] flex items-start gap-2 text-[11px] text-[#415B60]">
            <Info className="w-4 h-4 text-[#094C3D] shrink-0 mt-0.5" />
            <span>
              POS and ARPPB share the same session. Logging out will also sign you out of your ARPPB portal. Use <strong>Back to ARPPB</strong> to return without logging out.
            </span>
          </div>
        </div>

        {/* Footer Actions */}
        <div className="px-5 py-3.5 bg-[#FBFAF1] border-t border-[#E3EBD6] flex items-center justify-end gap-2.5">
          <button
            type="button"
            disabled={loggingOut}
            onClick={onCancel}
            className="px-4 py-2 rounded-xl border border-[#CBD5E1] bg-white hover:bg-[#F4F7F4] text-xs font-bold text-[#112E32] transition-colors cursor-pointer disabled:opacity-50"
          >
            Cancel
          </button>
          <button
            type="button"
            disabled={loggingOut}
            onClick={onConfirm}
            className="inline-flex items-center gap-1.5 px-4 py-2 rounded-xl bg-red-600 hover:bg-red-700 text-xs font-bold text-white shadow-sm transition-colors cursor-pointer disabled:opacity-70"
          >
            {loggingOut ? (
              <>
                <Loader2 className="w-3.5 h-3.5 animate-spin" />
                <span>Logging out...</span>
              </>
            ) : (
              <>
                <LogOut className="w-3.5 h-3.5" />
                <span>Yes, Logout</span>
              </>
            )}
          </button>
        </div>
      </div>
    </div>
  );
}
