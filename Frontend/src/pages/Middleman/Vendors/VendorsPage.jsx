import React, { useState, useMemo, useEffect } from 'react';
import { useNavigate, useLocation } from 'react-router-dom';
import { Plus } from 'lucide-react';
import { toast } from 'sonner';
import { useMiddleman } from '../../../context/middleman';
import { MiddlemanPageHeader } from '../components/layout/MiddlemanPageHeader';
import { VendorTable } from '../components/vendors/VendorTable';
import { VendorForm } from '../components/vendors/VendorForm';
import { VendorDetails } from '../components/vendors/VendorDetails';
import { PartnerSalesHistoryModal } from '../components/common/PartnerSalesHistoryModal';
import { ConfirmDialog } from '../components/common/ConfirmDialog';
import { SearchInput } from '../components/common/SearchInput';
import { FilterDropdown } from '../components/common/FilterDropdown';
import { Pagination } from '../components/common/Pagination';
import { SectionCard } from '../components/common/SectionCard';
import { VENDOR_BUSINESS_TYPES } from '../../../data/mock/middleman/vendorData';
import {
  fetchMiddlemanVendorByIdApi,
  fetchMiddlemanVendorHistoryApi,
  mapMiddlemanVendorSaleRecordDto,
} from '../../../services/middlemanVendorService';

export const VendorsPage = ({ initialOpenRegister = false }) => {
  const navigate = useNavigate();
  const location = useLocation();
  const { vendors, addVendor, updateVendor, deleteVendor, vendorSales, loadingStates } = useMiddleman();

  const [searchTerm, setSearchTerm] = useState('');
  const [typeFilter, setTypeFilter] = useState('ALL');
  const [districtFilter, setDistrictFilter] = useState('ALL');
  const [currentPage, setCurrentPage] = useState(1);
  const pageSize = 8;

  const shouldOpenRegister =
    initialOpenRegister ||
    location.pathname.endsWith('/register') ||
    location.pathname.endsWith('/add') ||
    Boolean(location.state?.openRegister);

  const [isFormOpen, setIsFormOpen] = useState(shouldOpenRegister);
  const [editingVendor, setEditingVendor] = useState(null);
  const [viewingVendor, setViewingVendor] = useState(null);
  const [historyVendor, setHistoryVendor] = useState(null);
  const [apiVendorHistory, setApiVendorHistory] = useState(null);
  const [deletingVendor, setDeletingVendor] = useState(null);

  const handleViewVendorHistory = async (v) => {
    setHistoryVendor(v);
    setApiVendorHistory(null);
    const id = v?.vendorId || v?.id;
    if (id) {
      const hist = await fetchMiddlemanVendorHistoryApi(id);
      const list = Array.isArray(hist?.sales) ? hist.sales : null;
      if (list) {
        setApiVendorHistory(list.map((s) => mapMiddlemanVendorSaleRecordDto(s)));
      }
    }
  };

  const handleViewVendor = async (v) => {
    setViewingVendor(v);
    const id = v?.vendorId || v?.id;
    if (id) {
      const detail = await fetchMiddlemanVendorByIdApi(id);
      if (detail) {
        setViewingVendor((prev) => (prev ? { ...prev, ...detail } : prev));
      }
    }
  };

  useEffect(() => {
    if (shouldOpenRegister) {
      setIsFormOpen(true);
    }
  }, [shouldOpenRegister]);

  const districts = useMemo(() => {
    return Array.from(new Set(vendors.map((v) => v.district).filter(Boolean)));
  }, [vendors]);

  const filteredVendors = useMemo(() => {
    return vendors.filter((v) => {
      const matchSearch =
        !searchTerm ||
        v.businessName.toLowerCase().includes(searchTerm.toLowerCase()) ||
        v.vendorId.toLowerCase().includes(searchTerm.toLowerCase()) ||
        v.ownerName.toLowerCase().includes(searchTerm.toLowerCase()) ||
        v.mobile.includes(searchTerm) ||
        (v.gstNumber && v.gstNumber.toLowerCase().includes(searchTerm.toLowerCase()));

      const matchType = typeFilter === 'ALL' || v.businessType === typeFilter;
      const matchDistrict = districtFilter === 'ALL' || v.district === districtFilter;

      return matchSearch && matchType && matchDistrict;
    });
  }, [vendors, searchTerm, typeFilter, districtFilter]);

  const totalItems = filteredVendors.length;
  const paginatedVendors = filteredVendors.slice((currentPage - 1) * pageSize, currentPage * pageSize);

  const handleCloseForm = () => {
    setIsFormOpen(false);
    setEditingVendor(null);
    if (location.pathname.endsWith('/register') || location.pathname.endsWith('/add')) {
      navigate('/middleman/vendors', { replace: true });
    }
  };

  const handleSaveVendor = async (formData) => {
    try {
      if (editingVendor) {
        await updateVendor(editingVendor.vendorId, formData);
        toast.success('Vendor details updated.');
      } else {
        await addVendor(formData);
        toast.success('Vendor registered successfully.');
      }
      handleCloseForm();
    } catch (err) {
      toast.error(err?.message || 'Failed to save vendor details.');
    }
  };

  return (
    <div className="space-y-6">
      <MiddlemanPageHeader
        title="Vendors & Wholesale Buyers"
        subtitle={`Total: ${vendors.length} registered agro-businesses, processing mills, and traders`}
        actions={
          <button
            type="button"
            onClick={() => {
              setEditingVendor(null);
              setIsFormOpen(true);
              navigate('/middleman/vendors/register');
            }}
            className="inline-flex items-center gap-2 px-4 py-2.5 rounded-xl text-xs sm:text-sm font-semibold bg-[#0F766E] text-white hover:bg-[#115E59] shadow-sm cursor-pointer transition-all"
          >
            <Plus className="w-4 h-4" />
            <span>Add Vendor</span>
          </button>
        }
      />

      {/* Filters Row */}
      <div className="flex flex-col sm:flex-row items-stretch sm:items-center justify-between gap-3 bg-white p-4 rounded-2xl border border-[#E2E8F0]">
        <SearchInput
          value={searchTerm}
          onChange={(val) => {
            setSearchTerm(val);
            setCurrentPage(1);
          }}
          placeholder="Search business, owner, GST, phone..."
          className="w-full sm:max-w-xs"
        />

        <div className="flex flex-wrap items-center gap-2.5">
          <FilterDropdown
            label="Business Type"
            value={typeFilter}
            onChange={(val) => {
              setTypeFilter(val);
              setCurrentPage(1);
            }}
            options={VENDOR_BUSINESS_TYPES}
          />

          <FilterDropdown
            label="District"
            value={districtFilter}
            onChange={(val) => {
              setDistrictFilter(val);
              setCurrentPage(1);
            }}
            options={districts}
          />
        </div>
      </div>

      {/* Table */}
      <SectionCard bodyClassName="p-0">
        <VendorTable
          vendors={paginatedVendors}
          loading={Boolean(loadingStates?.vendors) && vendors.length === 0}
          onView={handleViewVendor}
          onEdit={(v) => {
            setEditingVendor(v);
            setIsFormOpen(true);
          }}
          onViewSales={handleViewVendorHistory}
          onDelete={(v) => setDeletingVendor(v)}
        />

        <Pagination
          currentPage={currentPage}
          totalItems={totalItems}
          pageSize={pageSize}
          onPageChange={setCurrentPage}
        />
      </SectionCard>

      {/* Add / Edit Modal */}
      {isFormOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-black/40 backdrop-blur-xs animate-fadeIn">
          <div className="w-full max-w-2xl bg-white rounded-2xl shadow-2xl border border-[#E2E8F0] p-6 max-h-[90vh] overflow-y-auto">
            <h3 className="text-base sm:text-lg font-bold text-[#1F2937] mb-1">
              {editingVendor ? 'Edit Vendor Details' : 'Register New Vendor'}
            </h3>
            <p className="text-xs text-[#64748B] mb-5">
              Enter agro-commercial buyer details, business entity type, and GSTIN.
            </p>
            <VendorForm
              initialData={editingVendor}
              isEdit={Boolean(editingVendor)}
              onSave={handleSaveVendor}
              onCancel={handleCloseForm}
            />
          </div>
        </div>
      )}

      {/* View Modal */}
      {viewingVendor && (
        <VendorDetails
          vendor={viewingVendor}
          sales={vendorSales.filter((s) => s.vendorId === viewingVendor.vendorId)}
          onClose={() => setViewingVendor(null)}
          onEdit={(v) => {
            setViewingVendor(null);
            setEditingVendor(v);
            setIsFormOpen(true);
          }}
        />
      )}

      {historyVendor && (
        <PartnerSalesHistoryModal
          partnerName={historyVendor.businessName || historyVendor.ownerName}
          partnerCode={historyVendor.vendorId}
          partnerLabel="Vendor"
          receivablesDue={historyVendor.outstandingReceivables}
          sales={
            apiVendorHistory ||
            vendorSales.filter((s) => s.vendorId === historyVendor.vendorId)
          }
          onClose={() => {
            setHistoryVendor(null);
            setApiVendorHistory(null);
          }}
        />
      )}

      <ConfirmDialog
        isOpen={Boolean(deletingVendor)}
        title="Delete Vendor Record"
        message={`Delete ${deletingVendor?.businessName || 'this vendor'} (${deletingVendor?.vendorId || ''})? Vendors with sales or ledger history cannot be deleted.`}
        confirmLabel="Delete Vendor"
        isDanger
        onCancel={() => setDeletingVendor(null)}
        onConfirm={async () => {
          const target = deletingVendor;
          setDeletingVendor(null);
          if (!target) return;
          try {
            await deleteVendor(target.vendorId || target.id);
            toast.success('Vendor record deleted.');
          } catch (err) {
            toast.error(err?.response?.data?.message || err?.message || 'Unable to delete vendor.');
          }
        }}
      />
    </div>
  );
};

export default VendorsPage;
