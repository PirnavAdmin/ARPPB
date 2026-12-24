import React, { useEffect } from 'react';
import { useMiddleman } from '../../../context/middleman';
import SharedOtpConfirmations from '../../../components/shared/otp-confirmations/OtpConfirmations';
import { resendMiddlemanOtpApi } from '../../../services/middlemanConfirmationsService';
import { MiddlemanPageHeader } from '../components/layout/MiddlemanPageHeader';
import { CardGridSkeleton, TableSkeletonBody } from '../components/common/LoadingState';

const MIDDLEMAN_OTP_TABS = [
  { id: 'Farmer', label: 'Farmer Confirmations' },
  { id: 'Vendor', label: 'Vendor Confirmations' },
  { id: 'Customer', label: 'Customer Confirmations' },
  { id: 'All', label: 'All Confirmations' },
];

const MIDDLEMAN_OTP_STATUSES = ['Pending', 'Verified', 'Confirmed', 'Not Required', 'Cancelled', 'Rejected', 'Expired'];

export const OTPConfirmationsPage = () => {
  const {
    confirmations,
    loadingStates,
    confirmTransaction,
    rejectTransaction,
    refreshConfirmations,
  } = useMiddleman();

  useEffect(() => {
    refreshConfirmations?.();
  }, [refreshConfirmations]);

  const handleVerifyOtp = async ({ otpId, record, enteredCode, otp, enteredOtp }) => {
    const targetId =
      record?.confirmationCode ||
      record?.confirmationId ||
      record?.transactionId ||
      record?.id ||
      otpId;
    const code =
      enteredCode ||
      enteredOtp ||
      otp ||
      record?.demoOtpCode ||
      record?.otpCode ||
      '';
    if (!String(code).trim()) {
      return {
        success: false,
        message: 'Please enter the OTP code.',
      };
    }
    const result = await confirmTransaction(targetId, code);
    if (result && typeof result === 'object' && 'success' in result) {
      return result;
    }
    return {
      success: false,
      message: `Unable to verify transaction ${record?.transactionId || targetId}. Please try again.`,
    };
  };

  const handleRejectOtp = async (otpId, reason, record) => {
    const targetId =
      record?.confirmationCode ||
      record?.confirmationId ||
      record?.transactionId ||
      record?.id ||
      otpId;
    return await rejectTransaction(targetId, reason);
  };

  const handleResendOtp = async (_otpId, record) => {
    const targetId =
      record?.confirmationCode ||
      record?.confirmationId ||
      record?.transactionId ||
      record?.id ||
      _otpId;
    const res = await resendMiddlemanOtpApi(targetId).catch(() => null);
    await refreshConfirmations?.({ force: true });
    return res?.data?.demoOtpCode || res?.data?.otpCode || record?.demoOtpCode || '';
  };

  if (loadingStates?.confirmations && confirmations.length === 0) {
    return (
      <div className="space-y-6">
        <MiddlemanPageHeader
          title="OTP Confirmations & Transaction Security"
          subtitle="Multi-party OTP verification center for Farmer Purchases, Vendor Sales, and Customer Sales"
        />
        <CardGridSkeleton count={4} columnsClass="grid-cols-2 sm:grid-cols-4 gap-3.5" />
        <div className="w-full overflow-x-auto rounded-2xl border border-[#E2E8F0] bg-white shadow-xs">
          <table className="w-full text-left border-collapse">
            <thead>
              <tr className="bg-[#CCFBF1]/40 border-b border-[#E2E8F0]">
                {['Conf ID', 'Txn ID', 'Date', 'Party', 'Crop & Qty', 'Amount', 'OTP Status', 'Action'].map((h) => (
                  <th key={h} className="py-2.5 px-3.5 text-[11px] font-bold text-[#0F766E] uppercase tracking-wider">{h}</th>
                ))}
              </tr>
            </thead>
            <TableSkeletonBody columns={8} rows={6} />
          </table>
        </div>
      </div>
    );
  }

  return (
    <SharedOtpConfirmations
      portal="middleman"
      title="OTP Confirmations & Transaction Security"
      subtitle="Multi-party OTP verification center for Farmer Purchases, Vendor Sales, and Customer Sales"
      confirmations={confirmations}
      tabs={MIDDLEMAN_OTP_TABS}
      statusOptions={MIDDLEMAN_OTP_STATUSES}
      onVerifyOtp={handleVerifyOtp}
      onRejectOtp={handleRejectOtp}
      onResendOtp={handleResendOtp}
      exportFilePrefix="Middleman_OTP_Confirmations_Log"
    />
  );
};

export default OTPConfirmationsPage;
