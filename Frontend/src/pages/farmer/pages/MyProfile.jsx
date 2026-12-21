import { useState, useEffect, useCallback, useRef } from 'react';
import GpsLocationPicker from '../../../components/shared/location/GpsLocationPicker';
import PROFILE_TOKENS from '../../../styles/profileDesignTokens';
import {
  UserCheck,
  Building2,
  MapPin,
  ShieldCheck,
  Lock,
  Pencil,
  Save,
  X,
  Landmark,
  CheckCircle2,
  AlertCircle,
  Loader2,
  Upload,
  Camera,
  Trash2,
} from 'lucide-react';
import { toast } from 'sonner';
import { useFarmer } from '../context/FarmerContext';
import { useAuth } from '../../../hooks/useAuth';
import { useOTPVerification } from '../../../hooks/useOTPVerification';
import {
  fetchFarmerProfileApi,
  fetchFarmerBankDetailsApi,
  updateFarmerProfileApi,
  updateFarmerBankDetailsApi,
  changeFarmerPasswordApi,
  mapFarmerDtoToProfile,
} from '../../../services/profileService';
import FarmerPageHeader from '../components/FarmerPageHeader';
import { AP_DISTRICTS, INDIAN_STATES } from '../../../utils/constants';
import { fetchLocationByPincode } from '../../../services/customer/pincodeService';

const ALLOWED_PHOTO_MIME_TYPES = ['image/jpeg', 'image/jpg', 'image/png', 'image/webp'];
const ALLOWED_PHOTO_EXTENSIONS = ['.jpg', '.jpeg', '.png', '.webp'];
const MAX_PHOTO_SIZE_BYTES = 5 * 1024 * 1024; // 5 MB

function formatPhotoSize(bytes = 0) {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${Math.round(bytes / 1024)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
}

export default function MyProfile() {
  const { profile, updateProfile, refreshProfile, refreshNotifications, isProfileLoading } = useFarmer();
  const { user, updateUserMobile } = useAuth();

  const [isLoadingProfile, setIsLoadingProfile] = useState(false);
  const [isSavingProfile, setIsSavingProfile] = useState(false);
  const [isEditing, setIsEditing] = useState(false);
  const [formData, setFormData] = useState({ ...profile });
  const [isPinLookupLoading, setIsPinLookupLoading] = useState(false);
  const [pinLookupStatus, setPinLookupStatus] = useState(null);
  const pinLookupAbortRef = useRef(null);
  const pinLookupSequenceRef = useRef(0);

  const [isEditingBank, setIsEditingBank] = useState(false);
  const [isSavingBank, setIsSavingBank] = useState(false);
  const [bankFormData, setBankFormData] = useState({ ...(profile.bankDetails || {}) });

  const [isPasswordModalOpen, setIsPasswordModalOpen] = useState(false);
  const [isChangingPassword, setIsChangingPassword] = useState(false);
  const [passwordError, setPasswordError] = useState('');
  const [passwordForm, setPasswordForm] = useState({
    currentPassword: '',
    newPassword: '',
    confirmPassword: '',
  });

  const [phoneValidationError, setPhoneValidationError] = useState('');
  const [otpInput, setOtpInput] = useState('');

  // Profile Photo Upload & Preview State
  const photoInputRef = useRef(null);
  const [pendingPhoto, setPendingPhoto] = useState('');
  const [pendingPhotoMeta, setPendingPhotoMeta] = useState(null);
  const [photoError, setPhotoError] = useState('');
  const [isReadingPhoto, setIsReadingPhoto] = useState(false);

  const {
    isOtpSent,
    isSending: isSendingOtp,
    isVerifying: isVerifyingOtp,
    isVerified: isMobileVerified,
    timer: otpCooldown,
    canResend,
    demoOtp: devOtp,
    error: otpError,
    verifiedTarget: verifiedPhone,
    requestOTP,
    verifyOTP,
    resendOTP,
    resetVerification,
    setError: setOtpError,
  } = useOTPVerification(30, { portal: 'farmer' });

  const resolvedUserId = user?.userId ?? profile?.userId ?? null;
  const loadRequestSeqRef = useRef(0);

  // Reset edit state cleanly when authenticated user switches
  const [trackedUserId, setTrackedUserId] = useState(resolvedUserId);
  if (resolvedUserId !== trackedUserId) {
    setTrackedUserId(resolvedUserId);
    setIsEditing(false);
    setIsEditingBank(false);
    setPendingPhoto('');
    setPendingPhotoMeta(null);
    setPhotoError('');
    setPinLookupStatus(null);
    setFormData({ ...profile });
    setBankFormData({ ...(profile.bankDetails || {}) });
  }

  // Keep form fields synchronized with fresh authoritative profile data when not editing
  useEffect(() => {
    if (!isEditing) {
      setFormData({ ...profile });
    }
  }, [profile, isEditing]);

  useEffect(() => {
    if (!isEditingBank) {
      setBankFormData({ ...(profile.bankDetails || {}) });
    }
  }, [profile.bankDetails, isEditingBank]);

  const loadProfileFromApi = useCallback(async () => {
    if (!resolvedUserId) return;
    const seq = ++loadRequestSeqRef.current;
    setIsLoadingProfile(true);
    try {
      if (typeof refreshProfile === 'function') {
        const mapped = await refreshProfile(resolvedUserId);
        if (seq !== loadRequestSeqRef.current) return;
        if (mapped && typeof mapped === 'object') {
          setFormData({ ...mapped });
          setBankFormData({ ...(mapped.bankDetails || {}) });
        }
        return;
      }

      const [data, directBank] = await Promise.all([
        fetchFarmerProfileApi(resolvedUserId),
        fetchFarmerBankDetailsApi(resolvedUserId, true).catch(() => null),
      ]);

      if (seq !== loadRequestSeqRef.current) return;

      if (data && typeof data === 'object') {
        const merged = {
          ...data,
          ...(directBank && typeof directBank === 'object'
            ? { bankDetails: { ...(data.bankDetails || {}), ...directBank } }
            : {}),
        };
        const mapped = mapFarmerDtoToProfile(merged, {
          userId: profile?.userId,
          profilePhoto: profile?.profilePhoto,
        });
        updateProfile(mapped, { silent: true, replace: true });
        setFormData({ ...mapped });
        setBankFormData({ ...(mapped.bankDetails || {}) });
      }
    } catch {
      // Gracefully retain existing state if network issue
    } finally {
      if (seq === loadRequestSeqRef.current) {
        setIsLoadingProfile(false);
      }
    }
  }, [resolvedUserId, refreshProfile, updateProfile]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    loadProfileFromApi();
  }, [loadProfileFromApi]);

  useEffect(() => () => {
    pinLookupSequenceRef.current += 1;
    pinLookupAbortRef.current?.abort();
  }, []);

  const currentCleanPhone = String(profile.mobileNumber || '').replace(/\D/g, '').slice(-10);
  const formCleanPhone = String(formData.mobileNumber || '').replace(/\D/g, '').slice(-10);
  const hasPhoneChanged = Boolean(formCleanPhone && currentCleanPhone && formCleanPhone !== currentCleanPhone);
  const isPhoneCurrentlyVerified = hasPhoneChanged && isMobileVerified && verifiedPhone === formCleanPhone;

  const handleStartEditing = () => {
    pinLookupAbortRef.current?.abort();
    pinLookupAbortRef.current = null;
    pinLookupSequenceRef.current += 1;
    setFormData({ ...profile });
    setPinLookupStatus(null);
    setIsPinLookupLoading(false);
    setIsEditing(true);
    resetVerification();
    setOtpInput('');
    setPhoneValidationError('');
  };

  const handleCancelEditing = () => {
    pinLookupAbortRef.current?.abort();
    pinLookupAbortRef.current = null;
    pinLookupSequenceRef.current += 1;
    setFormData({ ...profile });
    setPinLookupStatus(null);
    setIsPinLookupLoading(false);
    setIsEditing(false);
    resetVerification();
    setOtpInput('');
    setPhoneValidationError('');
  };

  const handleChange = (e) => {
    const { name, value } = e.target;
    if (name === 'pinCode') {
      const pinCode = String(value || '').replace(/\D/g, '').slice(0, 6);
      setFormData((prev) => ({
        ...prev,
        pinCode,
        ...(pinCode.length === 6 && pinCode !== prev.pinCode
          ? { village: '', mandal: '', district: '', state: '' }
          : {}),
      }));
      setPinLookupStatus(null);

      if (pinCode.length !== 6) {
        pinLookupSequenceRef.current += 1;
        pinLookupAbortRef.current?.abort();
        pinLookupAbortRef.current = null;
        setIsPinLookupLoading(false);
        return;
      }

      const controller = new AbortController();
      pinLookupAbortRef.current?.abort();
      pinLookupAbortRef.current = controller;
      const sequence = ++pinLookupSequenceRef.current;
      setIsPinLookupLoading(true);

      fetchLocationByPincode(pinCode, { signal: controller.signal })
        .then((result) => {
          if (sequence !== pinLookupSequenceRef.current || result.aborted) return;
          if (!result.success) {
            setPinLookupStatus({
              type: 'error',
              message: result.message || 'No location found for this PIN code.',
            });
            return;
          }

          setFormData((prev) => ({
            ...prev,
            village: result.locality || result.postOffices?.[0] || prev.village || '',
            mandal: result.mandal || prev.mandal || '',
            district: result.district || prev.district || '',
            state: result.state || prev.state || '',
          }));
          setPinLookupStatus({
            type: 'success',
            message: `Location detected: ${[
              result.locality || result.postOffices?.[0],
              result.mandal,
              result.district,
              result.state,
            ].filter(Boolean).join(', ')}`,
          });
        })
        .catch((error) => {
          if (error.name !== 'AbortError' && sequence === pinLookupSequenceRef.current) {
            setPinLookupStatus({
              type: 'error',
              message: 'Unable to detect location. Please enter the address details manually.',
            });
          }
        })
        .finally(() => {
          if (sequence === pinLookupSequenceRef.current) {
            setIsPinLookupLoading(false);
          }
        });
      return;
    }

    if (name === 'mobileNumber') {
      const digits = value.replace(/^\+?91\s*/, '').replace(/\D/g, '').slice(0, 10);
      setFormData((prev) => ({ ...prev, [name]: digits }));
      if (digits !== verifiedPhone) {
        resetVerification();
        setOtpInput('');
      }
      setPhoneValidationError('');
      return;
    }

    setFormData((prev) => ({ ...prev, [name]: value }));
  };

  const districtOptions = formData.district && !AP_DISTRICTS.includes(formData.district)
    ? [...AP_DISTRICTS, formData.district]
    : AP_DISTRICTS;
  const stateOptions = formData.state && !INDIAN_STATES.includes(formData.state)
    ? [...INDIAN_STATES, formData.state]
    : INDIAN_STATES;

  const handleBankChange = (e) => {
    const { name, value } = e.target;
    const field = name.replace('bank_', '');
    setBankFormData((prev) => ({
      ...prev,
      [field]: value,
    }));
  };

  const handleSendOtp = async () => {
    if (isSendingOtp) return;
    setPhoneValidationError('');
    if (!formCleanPhone || formCleanPhone.length !== 10 || !/^[6-9]\d{9}$/.test(formCleanPhone)) {
      setPhoneValidationError('Please enter a valid 10-digit Indian mobile number.');
      return;
    }

    try {
      const res = await requestOTP(formCleanPhone, {
        userId: resolvedUserId,
        customMessage: `Verification OTP sent to +91 ${formCleanPhone}.`,
        duplicateMessage: 'This mobile number is already registered. Please use a different mobile number.',
      });
      const devCode = String(res?.rawDevOtp || res?.demoOtp || '').replace(/\D/g, '').slice(0, 6);
      if (devCode.length === 6) {
        setOtpInput(devCode);
      }
      toast.info(`Verification OTP sent to +91 ${formCleanPhone}.`);
    } catch (err) {
      toast.error(err?.message || 'Failed to send OTP.');
    }
  };

  const handleVerifyOtp = async () => {
    if (isVerifyingOtp) return;
    setPhoneValidationError('');
    const cleanOtp = String(otpInput || '').trim();
    if (cleanOtp.length !== 6) {
      setOtpError('Please enter a complete 6-digit OTP code.');
      return;
    }

    try {
      await verifyOTP(formCleanPhone, cleanOtp, {
        userId: resolvedUserId,
        customVerifiedMessage: `Mobile number +91 ${formCleanPhone} verified successfully!`,
      });
      updateProfile({ mobileNumber: `+91 ${formCleanPhone}` }, { silent: true });
      updateUserMobile?.(formCleanPhone);
      toast.success(`Mobile number +91 ${formCleanPhone} verified and updated successfully!`);
    } catch (err) {
      toast.error(err?.message || 'Invalid or expired OTP code.');
    }
  };

  const handleResendOtp = async () => {
    if (!canResend || isSendingOtp) return;
    try {
      const res = await resendOTP(formCleanPhone, {
        userId: resolvedUserId,
        customMessage: `Verification OTP sent to +91 ${formCleanPhone}.`,
        duplicateMessage: 'This mobile number is already registered. Please use a different mobile number.',
      });
      const devCode = String(res?.rawDevOtp || res?.demoOtp || '').replace(/\D/g, '').slice(0, 6);
      if (devCode.length === 6) {
        setOtpInput(devCode);
      }
      toast.info(`Verification OTP resent to +91 ${formCleanPhone}.`);
    } catch {
      // Error captured in otpError
    }
  };

  const handleSave = async (e) => {
    e.preventDefault();

    if (hasPhoneChanged && !isPhoneCurrentlyVerified) {
      toast.error('Please verify your new mobile number with OTP before saving.');
      return;
    }

    const rawAltMobile = String(formData.alternateMobile || '').trim();
    const cleanAltMobile = rawAltMobile.replace(/\D/g, '').slice(-10);
    if (rawAltMobile && !/^[6-9]\d{9}$/.test(cleanAltMobile)) {
      toast.error('Please enter a valid 10-digit alternate contact number starting with 6-9.');
      return;
    }

    const finalMobile = hasPhoneChanged ? formCleanPhone : (formData.mobileNumber || '');

    setIsSavingProfile(true);
    try {
      const updatedDto = await updateFarmerProfileApi(
        {
          ...formData,
          mobileNumber: finalMobile,
          alternateMobile: cleanAltMobile || null,
        },
        resolvedUserId
      );

      let nextProfile;
      if (updatedDto && typeof updatedDto === 'object') {
        const mapped = mapFarmerDtoToProfile(updatedDto, {
          userId: profile?.userId,
          profilePhoto: profile?.profilePhoto,
        });
        const hasUnmaskedBank =
          profile?.bankDetails?.accountNumber &&
          !String(profile.bankDetails.accountNumber).includes('X') &&
          profile?.userId != null &&
          mapped?.userId != null &&
          Number(profile.userId) === Number(mapped.userId);
        nextProfile = {
          ...mapped,
          ...(hasUnmaskedBank ? { bankDetails: { ...profile.bankDetails } } : {}),
        };
      } else {
        const refreshed = typeof refreshProfile === 'function'
          ? await refreshProfile(resolvedUserId)
          : null;
        nextProfile = refreshed || {
          ...profile,
          ...formData,
          alternateMobile: cleanAltMobile || '',
          mobileNumber: finalMobile ? `+91 ${finalMobile.replace(/\D/g, '').slice(-10)}` : '',
        };
      }

      updateProfile(nextProfile, { silent: true, replace: true });
      setFormData({ ...nextProfile });
      setBankFormData({ ...(nextProfile.bankDetails || {}) });

      if (hasPhoneChanged) {
        updateUserMobile?.(finalMobile);
      }

      toast.success('Farmer profile details updated successfully!');
      setIsEditing(false);
      resetVerification();
      setOtpInput('');
    } catch (err) {
      toast.error(err?.message || 'Failed to update farmer profile.');
    } finally {
      setIsSavingProfile(false);
    }
  };

  const handleStartEditingBank = () => {
    setBankFormData({ ...(profile.bankDetails || {}) });
    setIsEditingBank(true);
  };

  const handleCancelEditingBank = () => {
    setBankFormData({ ...(profile.bankDetails || {}) });
    setIsEditingBank(false);
  };

  const handleSaveBankDetails = async (e) => {
    if (e) e.preventDefault();

    const holderName = String(bankFormData.accountHolderName || '').trim();
    const bankName = String(bankFormData.bankName || '').trim();
    const accountNo = String(bankFormData.accountNumber || '').trim();
    const ifsc = String(bankFormData.ifscCode || '').trim().toUpperCase();
    const branch = String(bankFormData.branchName || bankFormData.branch || '').trim();
    const upi = String(bankFormData.upiId || '').trim();

    if (!bankName) {
      toast.error('Bank Name is required.');
      return;
    }
    if (!holderName) {
      toast.error('Account Holder Name is required.');
      return;
    }
    if (!accountNo) {
      toast.error('Account Number is required.');
      return;
    }
    if (!/^\d{9,18}$/.test(accountNo)) {
      toast.error('Please enter a valid 9 to 18 digit bank account number.');
      return;
    }
    if (!ifsc) {
      toast.error('IFSC Code is required.');
      return;
    }
    if (!/^[A-Z]{4}0[A-Z0-9]{6}$/.test(ifsc)) {
      toast.error('Please enter a valid 11-character IFSC code (e.g. SBIN0001245).');
      return;
    }
    if (upi && !/^[\w.-]+@[\w-]+$/.test(upi)) {
      toast.error('Please enter a valid UPI ID (e.g. name@bank) or leave it empty.');
      return;
    }

    setIsSavingBank(true);
    try {
      const updatedBankDto = await updateFarmerBankDetailsApi(
        {
          ...bankFormData,
          bankName,
          accountHolderName: holderName,
          accountNumber: accountNo,
          ifscCode: ifsc,
          branchName: branch,
          upiId: upi,
        },
        resolvedUserId
      );

      const mergedBank = {
        ...profile.bankDetails,
        ...bankFormData,
        ...(updatedBankDto && typeof updatedBankDto === 'object' ? updatedBankDto : {}),
        bankName,
        accountHolderName: holderName,
        accountNumber: accountNo,
        fullAccountNumber: accountNo,
        ifscCode: ifsc,
        branch,
        branchName: branch,
        upiId: upi,
      };

      const updatedProfile = {
        ...profile,
        bankDetails: mergedBank,
      };
      updateProfile(updatedProfile, { silent: true });
      setBankFormData({ ...mergedBank });
      setFormData((prev) => ({
        ...prev,
        bankDetails: mergedBank,
      }));
      setIsEditingBank(false);
      toast.success('Bank settlement details updated successfully.');
    } catch (err) {
      toast.error(err?.message || 'Failed to update bank details.');
    } finally {
      setIsSavingBank(false);
    }
  };

  const handleChangePassword = async (e) => {
    e.preventDefault();
    setPasswordError('');

    if (!passwordForm.currentPassword) {
      setPasswordError('Current password is required.');
      return;
    }
    if (passwordForm.newPassword.length < 6) {
      setPasswordError('Password must be at least 6 characters long.');
      return;
    }
    if (passwordForm.newPassword !== passwordForm.confirmPassword) {
      setPasswordError('New passwords do not match.');
      return;
    }

    setIsChangingPassword(true);
    try {
      const res = await changeFarmerPasswordApi(
        {
          currentPassword: passwordForm.currentPassword,
          newPassword: passwordForm.newPassword,
          confirmNewPassword: passwordForm.confirmPassword,
        },
        resolvedUserId
      );
      toast.success(res.message || 'Password updated successfully!');
      setIsPasswordModalOpen(false);
      setPasswordForm({ currentPassword: '', newPassword: '', confirmPassword: '' });
      setPasswordError('');
    } catch (err) {
      setPasswordError(err?.message || 'Failed to change password.');
      toast.error(err?.message || 'Failed to change password.');
    } finally {
      setIsChangingPassword(false);
    }
  };

  const initials = (profile.farmerName || 'Farmer')
    .split(' ')
    .filter(Boolean)
    .map((n) => n[0])
    .join('')
    .slice(0, 2)
    .toUpperCase();

  const savedPhoto = profile.profilePhoto || '';
  const activeDisplayPhoto = pendingPhoto || savedPhoto;

  const handleOpenPhotoPicker = () => {
    setPhotoError('');
    photoInputRef.current?.click();
  };

  const handlePhotoFileSelect = (e) => {
    const file = e.target.files?.[0];
    // Reset input value so the same file can be re-selected after cancel or error
    e.target.value = '';
    if (!file) return;

    setPhotoError('');

    const fileName = String(file.name || '').toLowerCase();
    const hasValidExtension = ALLOWED_PHOTO_EXTENSIONS.some((ext) => fileName.endsWith(ext));
    const hasValidMime = !file.type || ALLOWED_PHOTO_MIME_TYPES.includes(file.type.toLowerCase());

    if (!hasValidExtension || !hasValidMime) {
      const msg = 'Invalid file format. Please select a JPG, JPEG, PNG, or WEBP image.';
      setPhotoError(msg);
      toast.error(msg);
      return;
    }

    if (file.size > MAX_PHOTO_SIZE_BYTES) {
      const msg = `Image size (${formatPhotoSize(file.size)}) exceeds the 5 MB maximum limit.`;
      setPhotoError(msg);
      toast.error(msg);
      return;
    }

    setIsReadingPhoto(true);
    const reader = new FileReader();
    reader.onload = () => {
      const result = String(reader.result || '');
      if (!result.startsWith('data:image/')) {
        const msg = 'Selected file could not be loaded as a valid image.';
        setPhotoError(msg);
        toast.error(msg);
        setIsReadingPhoto(false);
        return;
      }
      setPendingPhoto(result);
      setPendingPhotoMeta({
        name: file.name,
        size: file.size,
        type: file.type,
      });
      setIsReadingPhoto(false);
    };
    reader.onerror = () => {
      const msg = 'Unable to read the selected image file. Please try another photo.';
      setPhotoError(msg);
      toast.error(msg);
      setIsReadingPhoto(false);
    };
    reader.readAsDataURL(file);
  };

  const handleSavePhoto = async () => {
    if (!pendingPhoto) return;
    try {
      const updatedDto = await updateFarmerProfileApi({
        ...profile,
        ...formData,
        profilePhoto: pendingPhoto,
      });
      const savedUrl = updatedDto?.profilePicture ?? pendingPhoto;
      updateProfile({ profilePhoto: savedUrl }, { silent: true });
      setFormData((prev) => ({ ...prev, profilePhoto: savedUrl }));
      setPendingPhoto('');
      setPendingPhotoMeta(null);
      setPhotoError('');
      toast.success('Profile photo saved successfully.');
      refreshNotifications?.();
    } catch (err) {
      const msg = err?.message || 'Failed to save profile photo.';
      setPhotoError(msg);
      toast.error(msg);
    }
  };

  const handleCancelPhotoPreview = () => {
    setPendingPhoto('');
    setPendingPhotoMeta(null);
    setPhotoError('');
  };

  const handleRemovePhoto = async () => {
    setPendingPhoto('');
    setPendingPhotoMeta(null);
    setPhotoError('');
    try {
      await updateFarmerProfileApi({
        ...profile,
        ...formData,
        profilePhoto: '',
      });
      updateProfile({ profilePhoto: '' }, { silent: true });
      setFormData((prev) => ({ ...prev, profilePhoto: '' }));
      toast.info('Profile photo removed.');
      refreshNotifications?.();
    } catch (err) {
      const msg = err?.message || 'Failed to remove profile photo.';
      setPhotoError(msg);
      toast.error(msg);
    }
  };

  const handlePhotoRenderError = () => {
    const msg = 'The selected file could not be rendered as an image.';
    setPhotoError(msg);
    if (pendingPhoto) {
      setPendingPhoto('');
      setPendingPhotoMeta(null);
    } else if (savedPhoto) {
      updateProfile({ profilePhoto: '' }, { silent: true });
      setFormData((prev) => ({ ...prev, profilePhoto: '' }));
    }
  };

  return (
    <div className="space-y-6">
      {/* Page Header (Matches VendorPageHeader & CustomerPageHeader) */}
      <FarmerPageHeader
        title="My Farmer Profile & Settlement Treasury"
        subtitle="Manage your agricultural producer registry, Kisan ID, farm acreage, contact credentials, and bank settlement account."
        icon={UserCheck}
        badge="Verified Agricultural Producer"
        actions={
          <div className="flex flex-wrap items-center gap-2.5">
            <button
              type="button"
              onClick={() => {
                setPasswordForm({ currentPassword: '', newPassword: '', confirmPassword: '' });
                setPasswordError('');
                setIsPasswordModalOpen(true);
              }}
              className="inline-flex items-center gap-1.5 px-3.5 h-9 rounded-xl text-xs font-semibold bg-white border border-[#E2E8F0] text-[#0F172A] hover:bg-[#F8FAFC] hover:text-[#0F766E] transition-all duration-200 cursor-pointer shadow-2xs"
            >
              <Lock className="w-3.5 h-3.5 text-[#0F766E]" />
              <span>Change Password</span>
            </button>

            {!isEditing ? (
              <button
                type="button"
                onClick={handleStartEditing}
                className="inline-flex items-center gap-1.5 px-4 h-9 rounded-xl text-xs font-semibold bg-[#0F766E] text-white hover:bg-[#115E59] transition-all duration-200 cursor-pointer shadow-xs"
              >
                <Pencil className="w-3.5 h-3.5 stroke-[2] shrink-0" />
                <span>Edit Profile</span>
              </button>
            ) : (
              <div className="flex items-center gap-2">
                <button
                  type="button"
                  onClick={handleCancelEditing}
                  disabled={isSavingProfile}
                  className="inline-flex items-center gap-1 px-3.5 h-9 rounded-xl text-xs font-semibold bg-white border border-[#E2E8F0] text-[#64748B] hover:text-[#0F172A] hover:bg-slate-50 transition-colors cursor-pointer"
                >
                  <X className="w-3.5 h-3.5" />
                  <span>Cancel</span>
                </button>
                <button
                  type="button"
                  onClick={handleSave}
                  disabled={isSavingProfile || isPinLookupLoading}
                  className="inline-flex items-center gap-1.5 px-4 h-9 rounded-xl text-xs font-semibold bg-[#0F766E] text-white hover:bg-[#115E59] transition-colors cursor-pointer shadow-xs disabled:opacity-50"
                >
                  {isSavingProfile ? (
                    <>
                      <Loader2 className="w-3.5 h-3.5 animate-spin" />
                      <span>Saving...</span>
                    </>
                  ) : (
                    <>
                      <Save className="w-3.5 h-3.5" />
                      <span>Save Changes</span>
                    </>
                  )}
                </button>
              </div>
            )}
          </div>
        }
      />

      {/* Loading banner if refreshing from server */}
      {(isLoadingProfile || isProfileLoading) && (
        <div className="p-3.5 rounded-2xl bg-emerald-50 border border-emerald-200 text-emerald-800 text-xs font-semibold flex items-center gap-2.5">
          <Loader2 className="w-4 h-4 animate-spin text-[#0F766E] shrink-0" />
          <span>Synchronizing verified agricultural producer records with backend ERP...</span>
        </div>
      )}

      {/* Producer Identity & Profile Photo Card */}
      <div className="bg-white border border-[#E2E8F0] rounded-2xl p-6 shadow-xs space-y-5">
        <div className="flex flex-col md:flex-row md:items-center justify-between gap-6">
          <div className="flex flex-col sm:flex-row items-start sm:items-center gap-5">
            {/* Circular Profile Image / Initials Avatar */}
            <div className="flex flex-col items-center gap-2 shrink-0">
              <div className="relative w-20 h-20 sm:w-24 sm:h-24 rounded-full bg-[#0F766E] text-white flex items-center justify-center font-extrabold text-2xl shrink-0 shadow-sm shadow-[#0F766E]/20 overflow-hidden border-2 border-[#14B8A6]/40">
                {activeDisplayPhoto ? (
                  <img
                    src={activeDisplayPhoto}
                    alt={profile.farmerName || 'Farmer Profile'}
                    onError={handlePhotoRenderError}
                    style={{ objectFit: 'cover' }}
                    className="w-full h-full object-cover"
                  />
                ) : (
                  <span>{initials}</span>
                )}
              </div>

              {pendingPhoto && (
                <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-amber-50 text-amber-700 border border-amber-200">
                  Unsaved Preview
                </span>
              )}
            </div>

            <div className="space-y-1.5">
              <div className="flex flex-wrap items-center gap-2.5">
                <h2 className="text-xl font-extrabold text-[#0F172A]">
                  {profile.farmerName || 'Farmer Producer'}
                </h2>
                <span className="inline-flex items-center gap-1 px-2.5 py-0.5 rounded-full text-xs font-bold bg-emerald-50 text-emerald-700 border border-emerald-200">
                  <CheckCircle2 className="w-3 h-3" />
                  Active Verified Producer
                </span>
              </div>

              <p className="text-xs text-[#64748B] flex flex-wrap items-center gap-2.5">
                <span className="inline-flex items-center gap-1 font-semibold text-[#0F172A]">
                  <Building2 className="w-3.5 h-3.5 text-[#0F766E]" />
                  {profile.farmName || 'Farm name not added'}
                </span>
                <span>•</span>
                <span className="inline-flex items-center gap-1">
                  <MapPin className="w-3.5 h-3.5 text-[#0F766E]" />
                  {[profile.village, profile.mandal, profile.district, profile.state].filter(Boolean).join(', ') || 'Location not added'}
                  {profile.pinCode ? ` - ${profile.pinCode}` : ''}
                </span>
              </p>

              <div className="flex flex-wrap items-center gap-2.5 pt-0.5 text-xs">
                <span className="px-2.5 py-0.5 rounded-lg bg-[#CCFBF1] text-[#0F766E] font-mono font-bold">
                  Kisan ID: {profile.farmerId || '—'}
                </span>
                <span className="px-2.5 py-0.5 rounded-lg bg-[#F8FAFC] border border-[#E2E8F0] font-semibold text-[#0F172A]">
                  Total Land: <strong>{profile.totalLandArea || '—'}</strong>
                </span>
                {profile.rating && (
                  <span className="px-2.5 py-0.5 rounded-lg bg-[#F8FAFC] border border-[#E2E8F0] font-semibold text-[#0F172A]">
                    Rating: <strong>{profile.rating}</strong>
                  </span>
                )}
              </div>

              {/* Hidden File Picker */}
              <input
                ref={photoInputRef}
                type="file"
                accept=".jpg,.jpeg,.png,.webp,image/jpeg,image/png,image/webp"
                onChange={handlePhotoFileSelect}
                className="hidden"
                aria-label="Choose farmer profile photo"
              />

              {/* Profile Photo Action Controls */}
              {isEditing && !pendingPhoto && (
                <div className="pt-2 flex flex-wrap items-center gap-2">
                  {!savedPhoto ? (
                    <button
                      type="button"
                      onClick={handleOpenPhotoPicker}
                      disabled={isReadingPhoto}
                      className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-semibold bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer disabled:opacity-50"
                    >
                      {isReadingPhoto ? (
                        <Loader2 className="w-3.5 h-3.5 animate-spin" />
                      ) : (
                        <Upload className="w-3.5 h-3.5" />
                      )}
                      <span>Upload Photo</span>
                    </button>
                  ) : (
                    <>
                      <button
                        type="button"
                        onClick={handleOpenPhotoPicker}
                        disabled={isReadingPhoto}
                        className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-semibold bg-[#CCFBF1] text-[#0F766E] border border-[#14B8A6]/30 hover:bg-[#0F766E] hover:text-white transition-colors cursor-pointer disabled:opacity-50"
                      >
                        {isReadingPhoto ? (
                          <Loader2 className="w-3.5 h-3.5 animate-spin" />
                        ) : (
                          <Camera className="w-3.5 h-3.5" />
                        )}
                        <span>Change Photo</span>
                      </button>
                      <button
                        type="button"
                        onClick={handleRemovePhoto}
                        className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-semibold bg-white border border-red-200 text-[#DC2626] hover:bg-red-50 transition-colors cursor-pointer"
                      >
                        <Trash2 className="w-3.5 h-3.5" />
                        <span>Remove Photo</span>
                      </button>
                    </>
                  )}
                  <span className="text-[11px] text-[#64748B]">
                    JPG, JPEG, PNG or WEBP • Max 5 MB
                  </span>
                </div>
              )}


              {photoError && (
                <div className="mt-1 inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl bg-red-50 border border-red-200 text-xs font-semibold text-red-700">
                  <AlertCircle className="w-3.5 h-3.5 shrink-0" />
                  <span>{photoError}</span>
                </div>
              )}
            </div>
          </div>

        </div>

        {/* Circular Image Preview Confirmation Panel before Saving */}
        {pendingPhoto && (
          <div className="p-4 rounded-xl bg-[#F8FAFC] border border-[#14B8A6]/40 flex flex-col sm:flex-row sm:items-center justify-between gap-4">
            <div className="flex items-center gap-4 min-w-0">
              <div className="w-16 h-16 rounded-full overflow-hidden border-2 border-[#0F766E] bg-white shrink-0 shadow-xs">
                <img
                  src={pendingPhoto}
                  alt="Selected profile preview"
                  onError={handlePhotoRenderError}
                  style={{ objectFit: 'cover' }}
                  className="w-full h-full object-cover"
                />
              </div>
              <div className="min-w-0 space-y-0.5">
                <div className="flex items-center gap-2 flex-wrap">
                  <span className="text-xs font-bold text-[#0F172A]">Photo Preview Ready</span>
                  <span className="px-2 py-0.5 rounded-full text-[10px] font-bold bg-[#CCFBF1] text-[#0F766E]">
                    Circular Crop
                  </span>
                </div>
                {pendingPhotoMeta && (
                  <p className="text-xs text-[#64748B] truncate">
                    {pendingPhotoMeta.name} ({formatPhotoSize(pendingPhotoMeta.size)})
                  </p>
                )}
                <p className="text-[11px] text-[#64748B]">
                  Review preview and click Save to apply for this session (server upload API not available).
                </p>
              </div>
            </div>

            <div className="flex flex-wrap items-center gap-2 shrink-0">
              <button
                type="button"
                onClick={handleOpenPhotoPicker}
                className="inline-flex items-center gap-1.5 px-3 h-9 rounded-xl text-xs font-semibold bg-white border border-[#E2E8F0] text-[#0F172A] hover:bg-slate-50 hover:text-[#0F766E] transition-colors cursor-pointer"
              >
                <Camera className="w-3.5 h-3.5 text-[#0F766E]" />
                <span>Change</span>
              </button>
              <button
                type="button"
                onClick={handleCancelPhotoPreview}
                className="inline-flex items-center gap-1 px-3 h-9 rounded-xl text-xs font-semibold bg-white border border-[#E2E8F0] text-[#64748B] hover:text-[#0F172A] hover:bg-slate-50 transition-colors cursor-pointer"
              >
                <X className="w-3.5 h-3.5" />
                <span>Cancel</span>
              </button>
              <button
                type="button"
                onClick={handleSavePhoto}
                className="inline-flex items-center gap-1.5 px-4 h-9 rounded-xl text-xs font-semibold bg-[#0F766E] text-white hover:bg-[#115E59] transition-colors cursor-pointer shadow-xs"
              >
                <Save className="w-3.5 h-3.5" />
                <span>Save</span>
              </button>
            </div>
          </div>
        )}
      </div>

      {/* Section 1: Personal & Contact Information */}
      <div className="bg-white rounded-2xl border border-[#E2E8F0] p-6 shadow-xs space-y-5">
        <div className="border-b border-[#E2E8F0] pb-3 flex items-center justify-between">
          <div>
            <h3 className="text-base font-bold text-[#0F766E] tracking-tight">
              1. Personal &amp; Contact Credentials
            </h3>
            <p className="text-xs text-[#64748B] mt-0.5">
              Verified identity details used for buyer communication, notifications, and transaction SMS
            </p>
          </div>
          {isEditing && (
            <span className="text-xs font-semibold text-[#0F766E] bg-[#CCFBF1] px-2.5 py-0.5 rounded-full">
              Editing Mode
            </span>
          )}
        </div>

        <div className="grid grid-cols-1 md:grid-cols-2 gap-5">
          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Farmer Full Name *
            </label>
            <input
              type="text"
              name="farmerName"
              value={formData.farmerName || ''}
              onChange={handleChange}
              disabled={!isEditing}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Kisan / Registry ID (Official)
            </label>
            <input
              type="text"
              value={formData.farmerId || ''}
              disabled
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm font-mono text-[#64748B] bg-[#F8FAFC]"
            />
          </div>

          <div>
            <div className="flex items-center justify-between mb-1.5">
              <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B]">
                Registered Mobile (SMS &amp; OTP) *
              </label>
              {isEditing && (
                hasPhoneChanged ? (
                  isPhoneCurrentlyVerified ? (
                    <span className="text-[11px] font-bold text-emerald-600 flex items-center gap-1">
                      <CheckCircle2 className="w-3.5 h-3.5" /> OTP Verified
                    </span>
                  ) : (
                    <span className="text-[11px] font-bold text-amber-600 flex items-center gap-1">
                      <AlertCircle className="w-3.5 h-3.5" /> Verification Required
                    </span>
                  )
                ) : (
                  <span className="text-[11px] font-semibold text-emerald-600">
                    ✓ Current Registered
                  </span>
                )
              )}
            </div>

            <div className="flex gap-2">
              <input
                type="tel"
                name="mobileNumber"
                value={formData.mobileNumber || ''}
                onChange={handleChange}
                disabled={!isEditing}
                placeholder=""
                className="flex-1 px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
              />
              {isEditing && hasPhoneChanged && !isPhoneCurrentlyVerified && (
                <button
                  type="button"
                  onClick={handleSendOtp}
                  disabled={!/^[6-9]\d{9}$/.test(formCleanPhone) || isSendingOtp}
                  className="px-3.5 py-2.5 rounded-xl bg-[#0F766E] hover:bg-[#115E59] text-white text-xs font-bold transition-colors cursor-pointer shrink-0 disabled:opacity-50"
                >
                  {isSendingOtp ? 'Sending...' : 'Send OTP'}
                </button>
              )}
            </div>

            {phoneValidationError && (
              <p className="text-xs text-red-600 mt-1 font-medium">{phoneValidationError}</p>
            )}

            {otpError && !isOtpSent && (
              <p className="text-xs text-red-600 mt-1 font-medium">{otpError}</p>
            )}

            {/* OTP Verification Dropdown Box when OTP is sent */}
            {isEditing && hasPhoneChanged && !isPhoneCurrentlyVerified && isOtpSent && (
              <div className="mt-3 p-4 rounded-xl bg-amber-50 border border-amber-200 space-y-3">
                <div className="flex items-center justify-between text-xs text-amber-900 font-semibold">
                  <span>Enter 6-digit OTP sent to +91 {formCleanPhone}</span>
                  {devOtp && (
                    <span className="font-mono bg-white px-2 py-0.5 rounded border border-amber-300 text-amber-800 font-bold">
                      Demo Code: {devOtp}
                    </span>
                  )}
                </div>

                <div className="flex gap-2">
                  <input
                    type="text"
                    inputMode="numeric"
                    maxLength={6}
                    value={otpInput}
                    onChange={(e) => setOtpInput(e.target.value.replace(/\D/g, '').slice(0, 6))}
                    onPaste={(e) => {
                      e.preventDefault();
                      const pasted = e.clipboardData.getData('text').replace(/\D/g, '').slice(0, 6);
                      if (pasted) setOtpInput(pasted);
                    }}
                    placeholder="Enter 6-digit OTP"
                    className="flex-1 px-3.5 py-2 rounded-xl bg-white border border-amber-300 text-sm font-mono tracking-widest text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30"
                  />
                  <button
                    type="button"
                    onClick={handleVerifyOtp}
                    disabled={otpInput.length !== 6 || isVerifyingOtp}
                    className="px-4 py-2 rounded-xl bg-[#0F766E] hover:bg-[#115E59] text-white text-xs font-bold transition-colors cursor-pointer disabled:opacity-50"
                  >
                    {isVerifyingOtp ? 'Verifying...' : 'Verify'}
                  </button>
                </div>

                {otpError && (
                  <p className="text-xs text-red-600 font-medium">{otpError}</p>
                )}

                <div className="flex items-center justify-between text-xs text-amber-800">
                  <span>Didn&apos;t receive OTP?</span>
                  <button
                    type="button"
                    onClick={handleResendOtp}
                    disabled={!canResend || isSendingOtp}
                    className="font-bold text-[#0F766E] hover:underline cursor-pointer disabled:opacity-50"
                  >
                    Resend Code {otpCooldown > 0 ? `(${otpCooldown}s)` : ''}
                  </button>
                </div>
              </div>
            )}
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Alternate Contact Number
            </label>
            <input
              type="tel"
              name="alternateMobile"
              value={formData.alternateMobile || ''}
              onChange={handleChange}
              disabled={!isEditing}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>

          <div className="md:col-span-2">
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Email Address (Optional)
            </label>
            <input
              type="email"
              name="email"
              value={formData.email || ''}
              onChange={handleChange}
              disabled={!isEditing}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>
        </div>
      </div>

      {/* Section 2: Farm & Agricultural Details */}
      <div className="bg-white rounded-2xl border border-[#E2E8F0] p-6 shadow-xs space-y-5">
        <div className="border-b border-[#E2E8F0] pb-3">
          <h3 className="text-base font-bold text-[#0F766E] tracking-tight">
            2. Farm Landholding &amp; Agricultural Specifications
          </h3>
          <p className="text-xs text-[#64748B] mt-0.5">
            Geographical location, soil composition, and crop acreage for Mandi crop quota compliance
          </p>
        </div>

        <div className="mb-4">
          <GpsLocationPicker
            portal="farmer"
            latitude={formData.latitude ?? null}
            longitude={formData.longitude ?? null}
            disabled={false}
            onLocationResolved={(lat, lng, resolved) => {
              if (!isEditing) setIsEditing(true);
              setFormData((prev) => ({
                ...prev,
                latitude: lat,
                longitude: lng,
                ...(resolved
                  ? {
                      address: resolved.address || prev.address,
                      village:
                        resolved.village ||
                        resolved.locality ||
                        resolved.area ||
                        resolved.city ||
                        prev.village,
                      mandal: resolved.mandal || resolved.locality || prev.mandal,
                      district: resolved.district || prev.district,
                      state: resolved.state || prev.state,
                      pinCode: resolved.pinCode || prev.pinCode,
                    }
                  : {}),
              }));
            }}
          />
        </div>

        <div>
          <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
            Address
          </label>
          <input
            type="text"
            name="address"
            value={formData.address || ''}
            onChange={handleChange}
            disabled={!isEditing}
            placeholder=""
            className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
          />
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 gap-5">
          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Farm / Enterprise Name
            </label>
            <input
              type="text"
              name="farmName"
              value={formData.farmName || ''}
              onChange={handleChange}
              disabled={!isEditing}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Total Land Area (Acres)
            </label>
            <input
              type="text"
              name="totalLandArea"
              value={formData.totalLandArea || ''}
              onChange={handleChange}
              disabled={!isEditing}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Soil Composition / Type
            </label>
            <input
              type="text"
              name="soilType"
              value={formData.soilType || ''}
              onChange={handleChange}
              disabled={!isEditing}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Primary Harvested Crops
            </label>
            <input
              type="text"
              name="primaryCrops"
              value={
                Array.isArray(formData.primaryCrops)
                  ? formData.primaryCrops.join(', ')
                  : formData.primaryCrops || ''
              }
              onChange={handleChange}
              disabled={!isEditing}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-5">
          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Village / City / Locality
            </label>
            <input
              type="text"
              name="village"
              value={formData.village || ''}
              onChange={handleChange}
              disabled={!isEditing}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Mandal / Taluk
            </label>
            <input
              type="text"
              name="mandal"
              value={formData.mandal || ''}
              onChange={handleChange}
              disabled={!isEditing}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              District
            </label>
            {isEditing ? (
              <select
                name="district"
                value={formData.district || ''}
                onChange={handleChange}
                className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all cursor-pointer"
              >
                <option value="">Select district</option>
                {districtOptions.map((dist) => (
                  <option key={dist} value={dist}>
                    {dist}
                  </option>
                ))}
              </select>
            ) : (
              <input
                type="text"
                value={formData.district || ''}
                disabled
                className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#64748B] bg-[#F8FAFC]"
              />
            )}
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              State
            </label>
            {isEditing ? (
              <select
                name="state"
                value={formData.state || ''}
                onChange={handleChange}
                className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all cursor-pointer"
              >
                <option value="">Select state</option>
                {stateOptions.map((st) => (
                  <option key={st} value={st}>
                    {st}
                  </option>
                ))}
              </select>
            ) : (
              <input
                type="text"
                value={formData.state || ''}
                disabled
                className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#64748B] bg-[#F8FAFC]"
              />
            )}
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              PIN Code
              {isPinLookupLoading && (
                <span className="ml-2 inline-flex items-center gap-1 normal-case font-medium text-[#0F766E]">
                  <Loader2 className="w-3 h-3 animate-spin" />
                  Detecting location...
                </span>
              )}
            </label>
            <input
              type="text"
              name="pinCode"
              inputMode="numeric"
              maxLength={6}
              value={formData.pinCode || ''}
              onChange={handleChange}
              disabled={!isEditing}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
            {pinLookupStatus && (
              <p className={`mt-1 text-[11px] font-medium ${pinLookupStatus.type === 'success' ? 'text-[#0F766E]' : 'text-[#DC2626]'}`}>
                {pinLookupStatus.message}
              </p>
            )}
          </div>
        </div>
      </div>

      {/* Section 3: Bank Account for Direct Settlements */}
      <div className="bg-white rounded-2xl border border-[#E2E8F0] p-6 shadow-xs space-y-5">
        <div className="border-b border-[#E2E8F0] pb-3 flex flex-col sm:flex-row sm:items-center justify-between gap-3">
          <div>
            <div className="flex items-center gap-2">
              <Landmark className="w-5 h-5 text-[#0F766E]" />
              <h3 className="text-base font-bold text-[#0F766E] tracking-tight">
                3. Settlement Bank Account Details
              </h3>
            </div>
            <p className="text-xs text-[#64748B] mt-0.5">
              Authorizes direct Mandi ECS, RTGS, and vendor payment deposits into your verified farmer account
            </p>
          </div>

          {!isEditingBank ? (
            <button
              type="button"
              onClick={handleStartEditingBank}
              className="inline-flex items-center gap-1.5 px-3.5 h-8 rounded-xl text-xs font-semibold border border-[#E2E8F0] bg-white text-[#0F766E] hover:bg-[#F8FAFC] transition-colors cursor-pointer shrink-0 self-start sm:self-auto"
            >
              <Pencil className="w-3.5 h-3.5" />
              <span>Update Bank Account</span>
            </button>
          ) : (
            <div className="flex items-center gap-2 shrink-0">
              <button
                type="button"
                onClick={handleCancelEditingBank}
                disabled={isSavingBank}
                className="px-3 h-8 rounded-xl text-xs font-semibold border border-[#E2E8F0] bg-white text-[#64748B] hover:text-[#0F172A] transition-colors cursor-pointer"
              >
                Cancel
              </button>
              <button
                type="button"
                onClick={handleSaveBankDetails}
                disabled={isSavingBank}
                className="inline-flex items-center gap-1 px-3.5 h-8 rounded-xl text-xs font-semibold bg-[#0F766E] text-white hover:bg-[#115E59] transition-colors cursor-pointer shadow-xs disabled:opacity-50"
              >
                {isSavingBank ? 'Saving...' : 'Save Bank Details'}
              </button>
            </div>
          )}
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-5">
          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Bank Name *
            </label>
            <input
              type="text"
              name="bank_bankName"
              value={bankFormData.bankName || ''}
              onChange={handleBankChange}
              disabled={!isEditingBank}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Account Holder Name *
            </label>
            <input
              type="text"
              name="bank_accountHolderName"
              value={bankFormData.accountHolderName || ''}
              onChange={handleBankChange}
              disabled={!isEditingBank}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Account Number *
            </label>
            <input
              type="text"
              name="bank_accountNumber"
              value={bankFormData.accountNumber || ''}
              onChange={handleBankChange}
              disabled={!isEditingBank}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm font-mono text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              IFSC Code *
            </label>
            <input
              type="text"
              name="bank_ifscCode"
              value={bankFormData.ifscCode || ''}
              onChange={handleBankChange}
              disabled={!isEditingBank}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm font-mono uppercase text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              Branch Name
            </label>
            <input
              type="text"
              name="bank_branchName"
              value={bankFormData.branchName || ''}
              onChange={handleBankChange}
              disabled={!isEditingBank}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>

          <div>
            <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1.5">
              UPI VPA ID (Optional)
            </label>
            <input
              type="text"
              name="bank_upiId"
              value={bankFormData.upiId || ''}
              onChange={handleBankChange}
              disabled={!isEditingBank}
              placeholder=""
              className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] bg-white focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E] transition-all disabled:bg-[#F8FAFC] disabled:text-[#64748B]"
            />
          </div>
        </div>
      </div>

      {/* Change Password Modal */}
      {isPasswordModalOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center p-4 bg-slate-900/50 backdrop-blur-xs">
          <div className="bg-white rounded-2xl border border-[#E2E8F0] shadow-2xl max-w-md w-full p-6 space-y-4 animate-in fade-in zoom-in-95 duration-150">
            <div className="flex items-center justify-between pb-3 border-b border-[#E2E8F0]">
              <div className="flex items-center gap-2">
                <div className="w-8 h-8 rounded-xl bg-[#CCFBF1] text-[#0F766E] flex items-center justify-center">
                  <Lock className="w-4 h-4 stroke-[2]" />
                </div>
                <h3 className="text-base font-bold text-[#0F172A]">
                  Change Account Password
                </h3>
              </div>
              <button
                type="button"
                onClick={() => setIsPasswordModalOpen(false)}
                className="p-1 rounded-lg text-slate-400 hover:text-slate-600 hover:bg-slate-100 transition-colors cursor-pointer"
              >
                <X className="w-4 h-4" />
              </button>
            </div>

            <form onSubmit={handleChangePassword} className="space-y-4">
              {passwordError && (
                <div className="p-3 rounded-xl bg-red-50 border border-red-200 text-xs text-red-700 font-semibold">
                  {passwordError}
                </div>
              )}

              <div>
                <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1">
                  Current Password *
                </label>
                <input
                  type="password"
                  value={passwordForm.currentPassword}
                  onChange={(e) =>
                    setPasswordForm((p) => ({ ...p, currentPassword: e.target.value }))
                  }
                  required
                  placeholder="Enter current password"
                  className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E]"
                />
              </div>

              <div>
                <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1">
                  New Password *
                </label>
                <input
                  type="password"
                  value={passwordForm.newPassword}
                  onChange={(e) =>
                    setPasswordForm((p) => ({ ...p, newPassword: e.target.value }))
                  }
                  required
                  minLength={6}
                  placeholder="At least 6 characters"
                  className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E]"
                />
              </div>

              <div>
                <label className="block text-xs font-bold uppercase tracking-wider text-[#64748B] mb-1">
                  Confirm New Password *
                </label>
                <input
                  type="password"
                  value={passwordForm.confirmPassword}
                  onChange={(e) =>
                    setPasswordForm((p) => ({ ...p, confirmPassword: e.target.value }))
                  }
                  required
                  placeholder="Re-enter new password"
                  className="w-full px-3.5 py-2.5 rounded-xl border border-[#E2E8F0] text-sm text-[#0F172A] focus:outline-none focus:ring-2 focus:ring-[#0F766E]/30 focus:border-[#0F766E]"
                />
              </div>

              <div className="pt-2 flex items-center justify-end gap-2.5 border-t border-[#E2E8F0]">
                <button
                  type="button"
                  onClick={() => setIsPasswordModalOpen(false)}
                  disabled={isChangingPassword}
                  className="px-4 py-2 rounded-xl text-xs font-semibold border border-[#E2E8F0] text-[#64748B] hover:text-[#0F172A] hover:bg-slate-50 transition-colors cursor-pointer"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  disabled={isChangingPassword}
                  className="px-4 py-2 rounded-xl text-xs font-bold bg-[#0F766E] text-white hover:bg-[#115E59] transition-colors cursor-pointer shadow-xs disabled:opacity-50"
                >
                  {isChangingPassword ? 'Updating...' : 'Update Password'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
    </div>
  );
}
