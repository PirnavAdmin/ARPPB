import React, { useState, useMemo, useEffect } from 'react';
import { useNavigate, useLocation } from 'react-router-dom';
import { Plus } from 'lucide-react';
import { toast } from 'sonner';
import { useMiddleman } from '../../../context/middleman';
import { MiddlemanPageHeader } from '../components/layout/MiddlemanPageHeader';
import { CustomerTable } from '../components/customers/CustomerTable';
import { CustomerForm } from '../components/customers/CustomerForm';
import { CustomerDetails } from '../components/customers/CustomerDetails';
import { PartnerSalesHistoryModal } from '../components/common/PartnerSalesHistoryModal';
import { ConfirmDialog } from '../components/common/ConfirmDialog';
import { SearchInput } from '../components/common/SearchInput';
import { FilterDropdown } from '../components/common/FilterDropdown';
import { Pagination } from '../components/common/Pagination';
import { SectionCard } from '../components/common/SectionCard';
import {
  fetchMiddlemanCustomerByIdApi,
  fetchMiddlemanCustomerHistoryApi,
  mapMiddlemanCustomerSaleDto,
} from '../../../services/middlemanCustomerService';

export const CustomersPage = ({ initialOpenRegister = false }) => {
  const navigate = useNavigate();
  const location = useLocation();
  const { customers, addCustomer, updateCustomer, deleteCustomer, customerSales, loadingStates } = useMiddleman();

  // Detect whether to open register form immediately
  const shouldOpenRegister =
    initialOpenRegister ||
    location.pathname.endsWith('/register') ||
    location.pathname.endsWith('/add') ||
    Boolean(location.state?.openRegister);

  const [searchTerm, setSearchTerm] = useState('');
  const [districtFilter, setDistrictFilter] = useState('ALL');
  const [currentPage, setCurrentPage] = useState(1);
  const pageSize = 8;

  const [isFormOpen, setIsFormOpen] = useState(shouldOpenRegister);
  const [editingCustomer, setEditingCustomer] = useState(null);
  const [viewingCustomer, setViewingCustomer] = useState(null);
  const [historyCustomer, setHistoryCustomer] = useState(null);
  const [apiCustomerHistory, setApiCustomerHistory] = useState(null);
  const [deletingCustomer, setDeletingCustomer] = useState(null);

  const handleViewCustomerHistory = async (c) => {
    setHistoryCustomer(c);
    setApiCustomerHistory(null);
    const id = c?.customerId || c?.id;
    if (id) {
      const hist = await fetchMiddlemanCustomerHistoryApi(id);
      const list = Array.isArray(hist?.sales) ? hist.sales : null;
      if (list) {
        setApiCustomerHistory(list.map((s) => mapMiddlemanCustomerSaleDto(s)));
      }
    }
  };

  const handleViewCustomer = async (c) => {
    setViewingCustomer(c);
    const id = c?.customerId || c?.id;
    if (id) {
      const detail = await fetchMiddlemanCustomerByIdApi(id);
      if (detail) {
        setViewingCustomer((prev) => (prev ? { ...prev, ...detail } : prev));
      }
    }
  };

  useEffect(() => {
    if (shouldOpenRegister) {
      setIsFormOpen(true);
    }
  }, [shouldOpenRegister]);

  const districts = useMemo(() => {
    return Array.from(new Set(customers.map((c) => c.district).filter(Boolean)));
  }, [customers]);

  const filteredCustomers = useMemo(() => {
    return customers.filter((c) => {
      const matchSearch =
        !searchTerm ||
        c.name.toLowerCase().includes(searchTerm.toLowerCase()) ||
        c.customerId.toLowerCase().includes(searchTerm.toLowerCase()) ||
        c.mobile.includes(searchTerm) ||
        (c.address && c.address.toLowerCase().includes(searchTerm.toLowerCase()));

      const matchDistrict = districtFilter === 'ALL' || c.district === districtFilter;

      return matchSearch && matchDistrict;
    });
  }, [customers, searchTerm, districtFilter]);

  const totalItems = filteredCustomers.length;
  const paginatedCustomers = filteredCustomers.slice((currentPage - 1) * pageSize, currentPage * pageSize);

  const handleCloseForm = () => {
    setIsFormOpen(false);
    setEditingCustomer(null);
    if (location.pathname.endsWith('/register') || location.pathname.endsWith('/add')) {
      navigate('/middleman/customers', { replace: true });
    }
  };

    const handleSaveCustomer = async (formData) => {
      try {
        if (editingCustomer) {
          await updateCustomer(editingCustomer.customerId, formData);
          toast.success('Customer details updated.');
        } else {
          await addCustomer(formData);
          toast.success('Customer registered successfully.');
        }
        handleCloseForm();
      } catch (err) {
        toast.error(err?.message || 'Failed to save customer details.');
      }
    };

    return (
      <div className="space-y-6">
        <MiddlemanPageHeader
          title="Direct Customers & Retail Buyers"
          subtitle={`Total: ${customers.length} registered consumer and retail buyers`}
          actions={
            <button
              type="button"
              onClick={() => {
                setEditingCustomer(null);
                setIsFormOpen(true);
                navigate('/middleman/customers/register');
              }}
              className="inline-flex items-center gap-2 px-4 py-2.5 rounded-xl text-xs sm:text-sm font-semibold bg-[#0F766E] text-white hover:bg-[#115E59] shadow-sm cursor-pointer transition-all"
            >
              <Plus className="w-4 h-4" />
              <span>Add Customer</span>
            </button>
          }
        />

        {/* Search & Filter */}
        <div className="flex flex-col sm:flex-row items-stretch sm:items-center justify-between gap-3 bg-white p-4 rounded-2xl border border-[#E2E8F0]">
          <SearchInput
            value={searchTerm}
            onChange={(val) => {
              setSearchTerm(val);
              setCurrentPage(1);
            }}
            placeholder="Search by name, ID, mobile, address..."
            className="w-full sm:max-w-xs"
          />

          <div className="flex flex-wrap items-center gap-2.5">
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
          <CustomerTable
            customers={paginatedCustomers}
            loading={Boolean(loadingStates?.customers) && customers.length === 0}
            onView={handleViewCustomer}
            onEdit={(c) => {
              setEditingCustomer(c);
              setIsFormOpen(true);
            }}
            onViewSales={handleViewCustomerHistory}
            onDelete={(c) => setDeletingCustomer(c)}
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
            <div className="w-full max-w-xl bg-white rounded-2xl shadow-2xl border border-[#E2E8F0] p-6 max-h-[90vh] overflow-y-auto">
              <h3 className="text-base sm:text-lg font-bold text-[#1F2937] mb-1">
                {editingCustomer ? 'Edit Customer Details' : 'Register New Customer'}
              </h3>
              <p className="text-xs text-[#64748B] mb-5">
                Enter customer / retail shop contact and delivery address.
              </p>
              <CustomerForm
                initialData={editingCustomer}
                isEdit={Boolean(editingCustomer)}
                onSave={handleSaveCustomer}
                onCancel={handleCloseForm}
              />
            </div>
          </div>
        )}

        {/* View Details Modal */}
        {viewingCustomer && (
          <CustomerDetails
            customer={viewingCustomer}
            sales={customerSales.filter((s) => s.customerId === viewingCustomer.customerId)}
            onClose={() => setViewingCustomer(null)}
            onEdit={(c) => {
              setViewingCustomer(null);
              setEditingCustomer(c);
              setIsFormOpen(true);
            }}
          />
        )}

        {historyCustomer && (
          <PartnerSalesHistoryModal
            partnerName={historyCustomer.name}
            partnerCode={historyCustomer.customerId}
            partnerLabel="Customer"
            receivablesDue={historyCustomer.outstandingReceivables}
            sales={
              apiCustomerHistory ||
              customerSales.filter((s) => s.customerId === historyCustomer.customerId)
            }
            onClose={() => {
              setHistoryCustomer(null);
              setApiCustomerHistory(null);
            }}
          />
        )}

        <ConfirmDialog
          isOpen={Boolean(deletingCustomer)}
          title="Delete Customer Record"
          message={`Delete ${deletingCustomer?.name || 'this customer'} (${deletingCustomer?.customerId || ''})? Customers with order or ledger history cannot be deleted.`}
          confirmLabel="Delete Customer"
          isDanger
          onCancel={() => setDeletingCustomer(null)}
          onConfirm={async () => {
            const target = deletingCustomer;
            setDeletingCustomer(null);
            if (!target) return;
            try {
              await deleteCustomer(target.customerId || target.id);
              toast.success('Customer record deleted.');
            } catch (err) {
              toast.error(err?.response?.data?.message || err?.message || 'Unable to delete customer.');
            }
          }}
        />
      </div>
    );
  };

  export default CustomersPage;
