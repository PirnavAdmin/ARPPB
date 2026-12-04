import { useState } from 'react';
import { Outlet } from 'react-router-dom';
import CustomerSidebar from './CustomerSidebar';
import CustomerNavbar from './CustomerNavbar';

export function CustomerLayout() {
  const [isSidebarCollapsed, setIsSidebarCollapsed] = useState(false);
  const [isMobileSidebarOpen, setIsMobileSidebarOpen] = useState(false);

  return (
    <div className="min-h-screen w-full bg-[#F5FAF8] text-[#0F172A] flex">
      <CustomerSidebar
        isCollapsed={isSidebarCollapsed}
        onToggleCollapse={() => setIsSidebarCollapsed((prev) => !prev)}
        isMobileOpen={isMobileSidebarOpen}
        onCloseMobile={() => setIsMobileSidebarOpen(false)}
      />

      <div
        className={`flex-1 flex flex-col min-w-0 transition-all duration-300 ${
          isSidebarCollapsed ? 'lg:pl-16' : 'lg:pl-56'
        }`}
      >
        <CustomerNavbar
          onOpenMobileSidebar={() => setIsMobileSidebarOpen(true)}
          onToggleDesktopSidebar={() => setIsSidebarCollapsed((prev) => !prev)}
        />

        <main className="flex-1 w-full min-w-0 px-4 py-4 sm:px-6 sm:py-5">
          <Outlet />
        </main>

        <footer className="px-4 sm:px-5 py-2.5 border-t border-[#E2E8F0] bg-white text-[11px] text-[#64748B] flex flex-col sm:flex-row items-center justify-between gap-2">
          <span>
            AgriConnect ERP &bull; Customer Portal
          </span>
          <span>
            Raw Agricultural Sourcing &bull; Traceable OTP Verification
          </span>
        </footer>
      </div>
    </div>
  );
}

export default CustomerLayout;

