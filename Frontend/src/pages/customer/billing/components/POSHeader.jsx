import { ArrowLeft, History, Receipt, ShoppingBag } from 'lucide-react';

export function POSHeader({
  billRefNumber,
  activeView,
  onToggleView,
  onBackToProfile,
}) {
  return (
    <header className="bg-white border border-[#E2E8F0] rounded-2xl px-4 sm:px-6 py-3.5 shadow-2xs flex flex-wrap items-center justify-between gap-3">
      <div className="flex items-center gap-3 min-w-0">
        <div className="w-10 h-10 rounded-xl bg-[#0F766E] text-white flex items-center justify-center shrink-0">
          <Receipt className="w-5 h-5" />
        </div>
        <div className="min-w-0">
          <div className="flex items-center gap-2 flex-wrap">
            <h1 className="text-base sm:text-lg font-extrabold text-[#1F2937] tracking-tight">
              AgriConnect POS
            </h1>
            <span className="px-2 py-0.5 rounded-full text-[10px] font-bold uppercase tracking-wider bg-[#CCFBF1] text-[#0F766E]">
              Direct Billing System
            </span>
          </div>
          <p className="text-xs text-[#64748B] truncate">
            Session Ref: <span className="font-mono font-semibold text-[#0F766E]">{billRefNumber}</span>
          </p>
        </div>
      </div>

      <div className="flex items-center gap-2 flex-wrap">
        <button
          type="button"
          onClick={() => onToggleView(activeView === 'history' ? 'pos' : 'history')}
          className={`inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-bold border transition-colors cursor-pointer ${
            activeView === 'history'
              ? 'bg-[#0F766E] text-white border-[#0F766E]'
              : 'bg-[#F5FAF8] text-[#0F766E] border-[#CCFBF1] hover:bg-[#CCFBF1]'
          }`}
        >
          {activeView === 'history' ? (
            <>
              <ShoppingBag className="w-3.5 h-3.5" />
              <span>Back to Billing Counter</span>
            </>
          ) : (
            <>
              <History className="w-3.5 h-3.5" />
              <span>Billing History</span>
            </>
          )}
        </button>

        <button
          type="button"
          onClick={onBackToProfile}
          className="inline-flex items-center gap-1.5 px-3.5 py-2 rounded-xl text-xs font-semibold border border-[#E2E8F0] bg-white text-[#1F2937] hover:bg-slate-50 transition-colors cursor-pointer"
        >
          <ArrowLeft className="w-3.5 h-3.5" />
          <span>Back to My Profile</span>
        </button>
      </div>
    </header>
  );
}
