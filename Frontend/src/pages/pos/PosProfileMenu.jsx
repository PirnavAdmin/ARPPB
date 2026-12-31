import { useEffect, useRef, useState } from 'react';
import {
  ChevronDown,
  User,
  Store,
  Settings,
  ArrowLeft,
  LogOut,
} from 'lucide-react';

function getInitials(name) {
  const parts = String(name || 'C').trim().split(/\s+/).filter(Boolean);
  if (parts.length === 0) return 'C';
  if (parts.length === 1) return parts[0].slice(0, 2).toUpperCase();
  return (parts[0][0] + parts[parts.length - 1][0]).toUpperCase();
}

export default function PosProfileMenu({
  userName,
  storeName,
  roleLabel,
  onMyProfile,
  onStoreDetails,
  onSettings,
  onBackToArppb,
  onLogoutClick,
}) {
  const [open, setOpen] = useState(false);
  const containerRef = useRef(null);

  useEffect(() => {
    if (!open) return undefined;
    const handleOutside = (e) => {
      if (containerRef.current && !containerRef.current.contains(e.target)) {
        setOpen(false);
      }
    };
    const handleKey = (e) => {
      if (e.key === 'Escape') setOpen(false);
    };
    document.addEventListener('mousedown', handleOutside);
    document.addEventListener('keydown', handleKey);
    return () => {
      document.removeEventListener('mousedown', handleOutside);
      document.removeEventListener('keydown', handleKey);
    };
  }, [open]);

  const runAction = (fn) => {
    setOpen(false);
    fn?.();
  };

  return (
    <div ref={containerRef} className="relative shrink-0">
      <button
        type="button"
        onClick={() => setOpen((v) => !v)}
        aria-haspopup="menu"
        aria-expanded={open}
        className="flex items-center gap-2 pl-1.5 pr-2.5 py-1 rounded-xl border border-[#E3EBD6] bg-[#F4F7F4]/70 hover:bg-[#E3EBD6]/60 transition-colors cursor-pointer"
      >
        <span className="w-7 h-7 rounded-lg bg-[#094C3D] text-[#D6ED92] text-[11px] font-extrabold flex items-center justify-center shrink-0">
          {getInitials(userName)}
        </span>
        <span className="hidden sm:block text-left leading-tight">
          <span className="block text-[11px] font-bold text-[#112E32] max-w-[140px] truncate">
            {userName || 'Cashier'}
          </span>
          <span className="block text-[10px] text-[#415B60] font-medium max-w-[140px] truncate">
            {roleLabel || 'Cashier'}
          </span>
        </span>
        <ChevronDown
          className={`w-3.5 h-3.5 text-[#415B60] transition-transform duration-150 ${
            open ? 'rotate-180' : ''
          }`}
        />
      </button>

      {open && (
        <div
          role="menu"
          className="absolute right-0 mt-2 w-64 rounded-2xl bg-white border border-[#E3EBD6] shadow-xl z-50 overflow-hidden arppb-dropdown-in origin-top-right"
        >
          {/* User Header */}
          <div className="px-4 py-3 bg-[#F4F7F4] border-b border-[#E3EBD6]">
            <div className="flex items-center gap-2.5">
              <div className="w-9 h-9 rounded-xl bg-[#094C3D] text-[#D6ED92] text-xs font-extrabold flex items-center justify-center shrink-0">
                {getInitials(userName)}
              </div>
              <div className="min-w-0">
                <div className="text-xs font-extrabold text-[#112E32] truncate">
                  {userName || 'Cashier'}
                </div>
                <div className="text-[11px] text-[#415B60] truncate">
                  {storeName || 'AgriConnect Store'}
                </div>
                <span className="inline-block mt-1 text-[10px] font-bold px-2 py-0.5 rounded-full bg-[#E3EBD6] text-[#094C3D]">
                  {roleLabel || 'Cashier'}
                </span>
              </div>
            </div>
          </div>

          {/* Menu Actions */}
          <div className="p-1.5 space-y-0.5">
            <button
              type="button"
              role="menuitem"
              onClick={() => runAction(onMyProfile)}
              className="w-full flex items-center gap-2.5 px-3 py-2 rounded-xl text-xs font-semibold text-[#112E32] hover:bg-[#F4F7F4] transition-colors cursor-pointer"
            >
              <User className="w-4 h-4 text-[#094C3D] shrink-0" />
              <span>My Profile</span>
            </button>
            <button
              type="button"
              role="menuitem"
              onClick={() => runAction(onStoreDetails)}
              className="w-full flex items-center gap-2.5 px-3 py-2 rounded-xl text-xs font-semibold text-[#112E32] hover:bg-[#F4F7F4] transition-colors cursor-pointer"
            >
              <Store className="w-4 h-4 text-[#094C3D] shrink-0" />
              <span>Store Details</span>
            </button>
            <button
              type="button"
              role="menuitem"
              onClick={() => runAction(onSettings)}
              className="w-full flex items-center gap-2.5 px-3 py-2 rounded-xl text-xs font-semibold text-[#112E32] hover:bg-[#F4F7F4] transition-colors cursor-pointer"
            >
              <Settings className="w-4 h-4 text-[#094C3D] shrink-0" />
              <span>Settings</span>
            </button>
            <button
              type="button"
              role="menuitem"
              onClick={() => runAction(onBackToArppb)}
              className="w-full flex items-center gap-2.5 px-3 py-2 rounded-xl text-xs font-semibold text-[#112E32] hover:bg-[#F4F7F4] transition-colors cursor-pointer"
            >
              <ArrowLeft className="w-4 h-4 text-[#094C3D] shrink-0" />
              <span>Back to ARPPB</span>
            </button>
          </div>

          <div className="border-t border-[#E3EBD6] p-1.5">
            <button
              type="button"
              role="menuitem"
              onClick={() => runAction(onLogoutClick)}
              className="w-full flex items-center gap-2.5 px-3 py-2 rounded-xl text-xs font-bold text-red-600 hover:bg-red-50 transition-colors cursor-pointer"
            >
              <LogOut className="w-4 h-4 text-red-600 shrink-0" />
              <span>Logout</span>
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
