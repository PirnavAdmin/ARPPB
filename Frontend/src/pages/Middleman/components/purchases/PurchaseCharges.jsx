import React from 'react';
import { FormField } from '../common/FormField';

export const PurchaseCharges = ({
  formData,
  onChange,
  logisticsRecipients = {},
  onRecipientChange,
  errors = {},
}) => {
  const expenseFields = [
    {
      name: 'transportation',
      label: 'Transportation Charges (₹)',
      recipientPlaceholder: 'Transporter / Fleet Name',
    },
    {
      name: 'loading',
      label: 'Loading / Weighing Charges (₹)',
      recipientPlaceholder: 'Labour / Weighbridge Name',
    },
    {
      name: 'otherCharges',
      label: 'Other Miscellaneous Charges (₹)',
      recipientPlaceholder: 'Service Provider / Agent Name',
    },
  ];

  return (
    <div className="grid grid-cols-1 sm:grid-cols-3 gap-3.5">
      {expenseFields.map((field) => {
        const amt = Number(formData[field.name]) || 0;
        const recipientErr = errors[`recipient_${field.name}`];
        return (
          <div key={field.name} className="space-y-2">
            <FormField label={field.label} name={field.name} error={errors[field.name]}>
              <input
                type="number"
                name={field.name}
                min="0"
                step="0.01"
                value={formData[field.name]}
                onChange={onChange}
                placeholder="0"
                className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none font-medium"
              />
            </FormField>

            {onRecipientChange && (
              <FormField
                label="Paid / Payable To"
                name={`recipient_${field.name}`}
                error={recipientErr}
              >
                <input
                  type="text"
                  value={logisticsRecipients[field.name] || ''}
                  onChange={(e) => onRecipientChange(field.name, e.target.value)}
                  disabled={amt <= 0}
                  placeholder={amt > 0 ? field.recipientPlaceholder : 'Enter charge amount first'}
                  className="w-full px-3 py-1.5 text-xs rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none disabled:bg-slate-50 disabled:text-slate-400"
                />
              </FormField>
            )}
          </div>
        );
      })}
    </div>
  );
};

export default PurchaseCharges;
