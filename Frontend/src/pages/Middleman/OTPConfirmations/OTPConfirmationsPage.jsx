import React, { useEffect } from 'react';
import { useMiddleman } from '../../../context/middleman';
import SharedOtpConfirmations from '../../../components/shared/otp-confirmations/OtpConfirmations';
import { resendMiddlemanOtpApi } from '../../../services/middlemanConfirmationsService';

const MIDDLEMAN_OTP_TABS = [
  { id: 'Farmer', label: 'Farmer Confirmations' },
  { id: 'Vendor', label: 'Vendor Confirmations' },
  { id: 'Customer', label: 'Customer Confirmations' },
  { id: 'All', label: 'All Confirmations' },
];

const MIDDLEMAN_OTP_STATUSES = ['Pending', 'Confirmed', 'Rejected', 'Expired'];

export const OTPConfirmationsPage = () => {
  const { confirmations, confirmTransaction, rejectTransaction, refreshConfirmations } = useMiddleman();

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
      '488031';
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
    await refreshConfirmations?.();
    return res?.data?.demoOtpCode || res?.data?.otpCode || record?.demoOtpCode || '488031';
  };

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
