/**
 * Shared styling-only design tokens for My Profile pages across
 * Customer, Vendor, Farmer, and Middleman portals.
 * Contains no business logic, state, or API dependencies.
 */
export const PROFILE_TOKENS = {
  pageContainer: 'w-full space-y-4 sm:space-y-5',
  card: 'bg-white rounded-xl border border-[#E2E8F0] shadow-2xs p-4 sm:p-5',
  sectionHeader: 'text-sm sm:text-base font-bold text-[#0F172A] mb-3 pb-2 border-b border-[#E2E8F0]',
  label: 'block text-xs font-semibold text-[#334155] mb-1.5',
  input:
    'w-full h-10 px-3 text-sm text-[#0F172A] bg-white border border-[#CBD5E1] rounded-lg focus:outline-none focus:ring-2 focus:ring-[#0F766E]/20 focus:border-[#0F766E] disabled:bg-[#F8FAFC] disabled:text-[#64748B]',
  select:
    'w-full h-10 px-3 text-sm text-[#0F172A] bg-white border border-[#CBD5E1] rounded-lg focus:outline-none focus:ring-2 focus:ring-[#0F766E]/20 focus:border-[#0F766E]',
  primaryButton:
    'inline-flex items-center justify-center gap-2 h-10 px-4 text-xs sm:text-sm font-semibold rounded-lg bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 disabled:cursor-not-allowed transition-colors cursor-pointer',
  secondaryButton:
    'inline-flex items-center justify-center gap-2 h-10 px-4 text-xs sm:text-sm font-semibold rounded-lg border border-[#CBD5E1] bg-white text-[#0F172A] hover:bg-[#F8FAFC] disabled:opacity-50 disabled:cursor-not-allowed transition-colors cursor-pointer',
  grid2Col: 'grid grid-cols-1 sm:grid-cols-2 gap-3.5 sm:gap-4',
};

export default PROFILE_TOKENS;

