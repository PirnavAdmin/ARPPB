import React, { useState, useEffect, useRef } from 'react';
import {
  Edit2,
  ShieldCheck,
  CheckCircle2,
  AlertCircle,
  Loader2,
  RefreshCw,
  MapPin,
  Search,
  X,
} from 'lucide-react';
import { useOTPVerification } from '../../../../hooks/useOTPVerification';
import { searchMiddlemanLocationSuggestions } from '../../../../services/profileService';
import { FormField } from '../common/FormField';
import { BusinessLogoUpload } from './BusinessLogoUpload';
import { BankDetails } from './BankDetails';
import GpsLocationPicker from '../../../../components/shared/location/GpsLocationPicker';

function extractLocationFields(source = {}) {
  return {
    businessAddress: source?.businessAddress || '',
    village: source?.village || '',
    mandal: source?.mandal || '',
    district: source?.district || '',
    state: source?.state || '',
    pinCode: source?.pinCode || '',
    country: source?.country || 'India',
    latitude:
      source?.latitude !== null && source?.latitude !== undefined && source?.latitude !== ''
        ? String(source.latitude)
        : '',
    longitude:
      source?.longitude !== null && source?.longitude !== undefined && source?.longitude !== ''
        ? String(source.longitude)
        : '',
  };
}

function parseCoordinateInput(value) {
  if (value === null || value === undefined || String(value).trim() === '') return null;
  const num = Number(value);
  return Number.isFinite(num) ? num : NaN;
}

export const ProfileForm = ({
  initialProfile,
  onSave,
  onSaveLocation,
}) => {
  // General profile editing state (Sections 1, 2, 4)
  const [isEditing, setIsEditing] = useState(false);
  const [isSaving, setIsSaving] = useState(false);
  const [formData, setFormData] = useState({ ...initialProfile });
  const [otpCode, setOtpCode] = useState('');
  const [phoneValidationError, setPhoneValidationError] = useState('');
  const [phoneSuccessBanner, setPhoneSuccessBanner] = useState('');
  const [upiValidationError, setUpiValidationError] = useState('');

  // Independent Principal Place of Business editing state (Section 3)
  const [isEditingLocation, setIsEditingLocation] = useState(false);
  const [isSavingLocation, setIsSavingLocation] = useState(false);
  const [locationData, setLocationData] = useState(() =>
    extractLocationFields(initialProfile)
  );
  const [locationError, setLocationError] = useState('');
  const [locationSuccess, setLocationSuccess] = useState('');

  // Forward Geocoding (Premises/Yard Address search suggestions)
  const [suggestions, setSuggestions] = useState([]);
  const [isSearchingAddress, setIsSearchingAddress] = useState(false);
  const [showSuggestions, setShowSuggestions] = useState(false);
  const [searchNotice, setSearchNotice] = useState('');
  const suppressNextSearchRef = useRef(false);
  const searchAbortRef = useRef(null);
  const addressContainerRef = useRef(null);

  const {
    isOtpSent,
    isSending,
    isVerifying,
    isVerified,
    timer,
    canResend,
    statusMessage,
    demoOtp,
    error: otpError,
    verifiedTarget,
    requestOTP,
    verifyOTP,
    resendOTP,
    resetVerification,
    setError: setOtpError,
  } = useOTPVerification(30, { portal: 'middleman' });

  // Keep non-editing snapshots synchronized whenever profile refreshes from backend
  useEffect(() => {
    if (!isEditing) {
      setFormData({ ...initialProfile });
    }
  }, [initialProfile, isEditing]);

  useEffect(() => {
    if (!isEditingLocation) {
      setLocationData(extractLocationFields(initialProfile));
    }
  }, [initialProfile, isEditingLocation]);

  // Close address suggestion dropdown when clicking outside
  useEffect(() => {
    const handleOutsideClick = (event) => {
      if (
        addressContainerRef.current &&
        !addressContainerRef.current.contains(event.target)
      ) {
        setShowSuggestions(false);
      }
    };
    document.addEventListener('mousedown', handleOutsideClick);
    return () => document.removeEventListener('mousedown', handleOutsideClick);
  }, []);

  // Debounced Forward Geocoding when typing in Premises/Yard Address
  useEffect(() => {
    if (!isEditingLocation) return undefined;

    if (suppressNextSearchRef.current) {
      suppressNextSearchRef.current = false;
      return undefined;
    }

    const query = String(locationData.businessAddress || '').trim();
    if (query.length < 3) {
      setSuggestions([]);
      setShowSuggestions(false);
      setSearchNotice('');
      return undefined;
    }

    const timerId = setTimeout(async () => {
      if (searchAbortRef.current) {
        searchAbortRef.current.abort();
      }
      const controller = new AbortController();
      searchAbortRef.current = controller;

      setIsSearchingAddress(true);
      setSearchNotice('');
      try {
        const items = await searchMiddlemanLocationSuggestions(
          query,
          controller.signal
        );
        setSuggestions(items);
        setShowSuggestions(true);
        if (items.length === 0) {
          setSearchNotice('No matching locations found. You can refine the address or pin the location on the map.');
        }
      } catch (err) {
        if (err?.name === 'CanceledError' || err?.code === 'ERR_CANCELED') {
          return;
        }
        setSuggestions([]);
        setShowSuggestions(false);
        setSearchNotice(err?.message || 'Address search is temporarily unavailable. You can still pin on the map.');
      } finally {
        setIsSearchingAddress(false);
      }
    }, 450);

    return () => {
      clearTimeout(timerId);
    };
  }, [locationData.businessAddress, isEditingLocation]);

  const handleManualAddressSearch = async () => {
    if (!isEditingLocation) return;
    const query = String(locationData.businessAddress || '').trim();
    if (query.length < 2) {
      setSearchNotice('Enter at least 2 characters in Premises/Yard Address to search.');
      return;
    }

    if (searchAbortRef.current) {
      searchAbortRef.current.abort();
    }
    const controller = new AbortController();
    searchAbortRef.current = controller;

    setIsSearchingAddress(true);
    setSearchNotice('');
    try {
      const items = await searchMiddlemanLocationSuggestions(query, controller.signal);
      setSuggestions(items);
      setShowSuggestions(true);
      if (items.length === 0) {
        setSearchNotice('No matching locations found. Try adding your town, district, or PIN code.');
      }
    } catch (err) {
      if (err?.name !== 'CanceledError' && err?.code !== 'ERR_CANCELED') {
        setSearchNotice(err?.message || 'Unable to search addresses right now.');
      }
    } finally {
      setIsSearchingAddress(false);
    }
  };

  const handleSelectSuggestion = (item) => {
    suppressNextSearchRef.current = true;
    setShowSuggestions(false);
    setSuggestions([]);
    setSearchNotice('');
    setLocationError('');
    setLocationData((prev) => ({
      ...prev,
      businessAddress: item.address || prev.businessAddress,
      village: item.village || prev.village,
      mandal: item.mandal || prev.mandal,
      district: item.district || prev.district,
      state: item.state || prev.state,
      pinCode: item.pinCode || prev.pinCode,
      country: item.country || prev.country || 'India',
      latitude:
        item.latitude !== null && item.latitude !== undefined
          ? String(item.latitude)
          : prev.latitude,
      longitude:
        item.longitude !== null && item.longitude !== undefined
          ? String(item.longitude)
          : prev.longitude,
    }));
  };

  const displayData = isEditing ? formData : initialProfile;
  const displayLocation = isEditingLocation
    ? locationData
    : extractLocationFields(initialProfile);

  const savedMobile = String(initialProfile?.mobile || '').replace(/\D/g, '');
  const currentMobile = String(formData.mobile || '').replace(/\D/g, '');
  const isMobileChanged = isEditing && currentMobile !== savedMobile;
  const isValidNewMobile = /^[6-9]\d{9}$/.test(currentMobile);
  const isNewMobileVerified =
    isMobileChanged && isVerified && verifiedTarget === currentMobile;

  const handleChange = (e) => {
    const { name, value } = e.target;
    if (name === 'mobile') {
      const digitsOnly = String(value || '')
        .replace(/\D/g, '')
        .slice(0, 10);
      setFormData((prev) => ({ ...prev, mobile: digitsOnly }));
      setPhoneValidationError('');
      setPhoneSuccessBanner('');
      if (isOtpSent || isVerified || otpError) {
        resetVerification();
        setOtpCode('');
      }
      return;
    }
    setFormData((prev) => ({ ...prev, [name]: value }));
  };

  const handleLocationFieldChange = (e) => {
    const { name, value } = e.target;
    setLocationError('');
    setLocationSuccess('');
    if (name === 'pinCode') {
      const digitsOnly = String(value || '').replace(/\D/g, '').slice(0, 6);
      setLocationData((prev) => ({ ...prev, pinCode: digitsOnly }));
      return;
    }
    if (name === 'businessAddress') {
      setSearchNotice('');
    }
    setLocationData((prev) => ({ ...prev, [name]: value }));
  };

  const handleBankChange = (e) => {
    const { name, value } = e.target;
    if (name === 'upiId' && upiValidationError) {
      setUpiValidationError('');
    }
    setFormData((prev) => ({
      ...prev,
      bankDetails: {
        ...(prev.bankDetails || {}),
        [name]: value,
      },
    }));
  };

  const handleLogoChange = (logoUrl) => {
    setFormData((prev) => ({ ...prev, logo: logoUrl }));
  };

  const handleVerifyNewNumber = async () => {
    setPhoneValidationError('');
    setPhoneSuccessBanner('');

    if (!currentMobile) {
      setPhoneValidationError('Mobile number is required.');
      return;
    }
    if (!isValidNewMobile) {
      setPhoneValidationError('Please enter a valid 10-digit Indian mobile number.');
      return;
    }
    if (!isMobileChanged) {
      setPhoneValidationError(
        'Please enter a new mobile number different from your current number.'
      );
      return;
    }

    setOtpCode('');
    try {
      await requestOTP(currentMobile, {
        customMessage: 'OTP sent successfully to your new mobile number.',
        duplicateMessage:
          'This mobile number is already registered. Please use a different mobile number.',
      });
    } catch {
      // Error is captured in otpError state
    }
  };

  const handleConfirmOtp = async () => {
    const cleanOtp = String(otpCode || '').replace(/\D/g, '');
    if (cleanOtp.length !== 6) {
      setOtpError('Please enter a valid 6-digit numeric OTP.');
      return;
    }

    try {
      await verifyOTP(currentMobile, cleanOtp, {
        customVerifiedMessage: 'New mobile number verified successfully.',
      });
    } catch {
      // Error is captured in otpError state
    }
  };

  const handleResendOtp = async () => {
    if (!canResend || isSending) return;
    setOtpCode('');
    try {
      await resendOTP(currentMobile, {
        customMessage: 'OTP sent successfully to your new mobile number.',
        duplicateMessage:
          'This mobile number is already registered. Please use a different mobile number.',
      });
    } catch {
      // Error is captured in otpError state
    }
  };

  const handleSubmit = async (e) => {
    e.preventDefault();
    if (!isEditing) return;
    setPhoneValidationError('');
    setUpiValidationError('');

    const cleanUpi = String(formData.bankDetails?.upiId ?? formData.upiId ?? '').trim();
    if (cleanUpi) {
      const validUpi =
        cleanUpi.length <= 255 &&
        /^[A-Za-z0-9._-]+@[A-Za-z0-9-]+$/.test(cleanUpi) &&
        !cleanUpi.includes('..') &&
        !cleanUpi.startsWith('.') &&
        !cleanUpi.startsWith('-');
      if (!validUpi) {
        setUpiValidationError('Invalid UPI ID format (e.g. username@upi).');
        return;
      }
    }

    if (!/^[6-9]\d{9}$/.test(currentMobile)) {
      setPhoneValidationError('Please enter a valid 10-digit Indian mobile number.');
      return;
    }

    const mobileChangedOnSubmit = currentMobile !== savedMobile;
    if (mobileChangedOnSubmit && !(isVerified && verifiedTarget === currentMobile)) {
      setPhoneValidationError(
        'Please verify your new mobile number with OTP before saving.'
      );
      return;
    }

    setIsSaving(true);
    try {
      // Always preserve saved Principal Place of Business fields when saving general profile edits
      const ok = await onSave(
        {
          ...formData,
          mobile: currentMobile,
          businessAddress: initialProfile?.businessAddress ?? formData.businessAddress,
          village: initialProfile?.village ?? formData.village,
          mandal: initialProfile?.mandal ?? formData.mandal,
          district: initialProfile?.district ?? formData.district,
          state: initialProfile?.state ?? formData.state,
          pinCode: initialProfile?.pinCode ?? formData.pinCode,
          country: initialProfile?.country ?? formData.country ?? 'India',
          latitude: initialProfile?.latitude ?? formData.latitude ?? null,
          longitude: initialProfile?.longitude ?? formData.longitude ?? null,
        },
        { mobileChanged: mobileChangedOnSubmit }
      );
      if (ok !== false) {
        resetVerification();
        setOtpCode('');
        setPhoneValidationError('');
        if (mobileChangedOnSubmit) {
          setPhoneSuccessBanner('Your mobile number has been updated successfully.');
        }
        setIsEditing(false);
      }
    } finally {
      setIsSaving(false);
    }
  };

  const handleCancel = () => {
    setFormData({ ...initialProfile });
    resetVerification();
    setOtpCode('');
    setPhoneValidationError('');
    setUpiValidationError('');
    setIsEditing(false);
  };

  // Independent Location Edit / Cancel / Save handlers
  const handleStartEditLocation = () => {
    suppressNextSearchRef.current = true;
    setLocationData(extractLocationFields(initialProfile));
    setLocationError('');
    setLocationSuccess('');
    setSearchNotice('');
    setSuggestions([]);
    setShowSuggestions(false);
    setIsEditingLocation(true);
  };

  const handleCancelLocation = () => {
    if (searchAbortRef.current) {
      searchAbortRef.current.abort();
    }
    suppressNextSearchRef.current = true;
    setLocationData(extractLocationFields(initialProfile));
    setLocationError('');
    setSearchNotice('');
    setSuggestions([]);
    setShowSuggestions(false);
    setIsEditingLocation(false);
  };

  const handleSaveLocationClick = async () => {
    setLocationError('');
    setLocationSuccess('');

    const cleanAddress = String(locationData.businessAddress || '').trim();
    const cleanVillage = String(locationData.village || '').trim();
    const cleanMandal = String(locationData.mandal || '').trim();
    const cleanDistrict = String(locationData.district || '').trim();
    const cleanState = String(locationData.state || '').trim();
    const cleanPin = String(locationData.pinCode || '').replace(/\D/g, '').slice(0, 6);
    const cleanCountry = String(locationData.country || '').trim() || 'India';

    const parsedLat = parseCoordinateInput(locationData.latitude);
    const parsedLng = parseCoordinateInput(locationData.longitude);

    if (cleanPin && !/^\d{6}$/.test(cleanPin)) {
      setLocationError('PIN Code must contain exactly 6 digits.');
      return;
    }

    if (Number.isNaN(parsedLat) || Number.isNaN(parsedLng)) {
      setLocationError('Latitude and Longitude must be valid decimal numbers.');
      return;
    }

    if ((parsedLat !== null) !== (parsedLng !== null)) {
      setLocationError('Please provide both Latitude and Longitude together, or leave both empty.');
      return;
    }

    if (parsedLat !== null && (parsedLat < -90 || parsedLat > 90)) {
      setLocationError('Latitude must be between -90 and 90.');
      return;
    }

    if (parsedLng !== null && (parsedLng < -180 || parsedLng > 180)) {
      setLocationError('Longitude must be between -180 and 180.');
      return;
    }

    if (parsedLat === 0 && parsedLng === 0) {
      setLocationError('Coordinates (0, 0) are invalid. Please pin your actual business location.');
      return;
    }

    if (!cleanAddress && !cleanDistrict && !cleanState && parsedLat === null) {
      setLocationError('Please enter a business address or select a location on the map before saving.');
      return;
    }

    setIsSavingLocation(true);
    try {
      const payload = {
        id: initialProfile?.id,
        businessAddress: cleanAddress,
        village: cleanVillage,
        mandal: cleanMandal,
        district: cleanDistrict,
        state: cleanState,
        pinCode: cleanPin,
        country: cleanCountry,
        latitude: parsedLat,
        longitude: parsedLng,
      };
      const ok = onSaveLocation
        ? await onSaveLocation(payload)
        : await onSave({ ...initialProfile, ...payload }, { locationOnly: true });

      if (ok !== false) {
        setShowSuggestions(false);
        setSuggestions([]);
        setSearchNotice('');
        setLocationSuccess('Business location saved successfully.');
        setIsEditingLocation(false);
        setTimeout(() => setLocationSuccess(''), 4000);
      }
    } catch (err) {
      setLocationError(err?.message || 'Failed to save business location.');
    } finally {
      setIsSavingLocation(false);
    }
  };

  // Compute safe numeric coordinates for the Leaflet map pin
  const mapLatNum = parseCoordinateInput(displayLocation.latitude);
  const mapLngNum = parseCoordinateInput(displayLocation.longitude);
  const validMapLat =
    mapLatNum !== null && !Number.isNaN(mapLatNum) && mapLatNum >= -90 && mapLatNum <= 90
      ? mapLatNum
      : null;
  const validMapLng =
    mapLngNum !== null && !Number.isNaN(mapLngNum) && mapLngNum >= -180 && mapLngNum <= 180
      ? mapLngNum
      : null;

  return (
    <form onSubmit={handleSubmit} className="space-y-6">
      {/* 1. Business Information Section */}
      <div className="bg-white p-5 sm:p-6 rounded-2xl border border-[#E2E8F0] shadow-xs space-y-4">
        <div className="flex items-center justify-between pb-2 border-b border-[#E2E8F0]">
          <h3 className="text-xs sm:text-sm font-bold uppercase tracking-wider text-[#0F766E]">
            1. Business Identification
          </h3>

          {!isEditing && (
            <button
              type="button"
              disabled={isEditingLocation}
              title={
                isEditingLocation
                  ? 'Save or cancel Business Location edits before editing the profile.'
                  : 'Edit Business Profile'
              }
              onClick={() => {
                setFormData({ ...initialProfile });
                resetVerification();
                setOtpCode('');
                setPhoneValidationError('');
                setIsEditing(true);
              }}
              className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-semibold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 disabled:cursor-not-allowed shadow-2xs cursor-pointer"
            >
              <Edit2 className="w-3.5 h-3.5" />
              <span>Edit Profile</span>
            </button>
          )}
        </div>

        {/* Logo Upload & Preview */}
        <BusinessLogoUpload
          logoUrl={displayData.logo}
          onLogoChange={handleLogoChange}
          businessName={displayData.businessName}
          disabled={!isEditing}
        />

        <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
          <FormField label="Middleman Portal ID" name="middlemanId">
            <input
              type="text"
              name="middlemanId"
              value={displayData.middlemanId || ''}
              disabled
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] bg-slate-100 text-slate-500 font-mono font-bold cursor-not-allowed"
            />
          </FormField>

          <FormField label="Registered Business Name" name="businessName" required>
            <input
              type="text"
              name="businessName"
              value={displayData.businessName || ''}
              onChange={handleChange}
              disabled={!isEditing}
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none font-bold disabled:bg-slate-50 disabled:text-slate-600"
            />
          </FormField>

          <FormField label="Registration License No." name="registrationNumber">
            <input
              type="text"
              name="registrationNumber"
              value={displayData.registrationNumber || ''}
              onChange={handleChange}
              disabled={!isEditing}
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none font-mono disabled:bg-slate-50 disabled:text-slate-600"
            />
          </FormField>
        </div>

        <div className="max-w-sm">
          <FormField label="GSTIN" name="gstNumber">
            <input
              type="text"
              name="gstNumber"
              value={displayData.gstNumber || ''}
              onChange={handleChange}
              disabled={!isEditing}
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none uppercase font-mono disabled:bg-slate-50 disabled:text-slate-600"
            />
          </FormField>
        </div>
      </div>

      {/* 2. Owner & Contact Details */}
      <div className="bg-white p-5 sm:p-6 rounded-2xl border border-[#E2E8F0] shadow-xs space-y-4">
        <h3 className="text-xs sm:text-sm font-bold uppercase tracking-wider text-[#0F766E] border-b border-[#E2E8F0] pb-2">
          2. Owner &amp; Contact Information
        </h3>

        <div className="grid grid-cols-1 sm:grid-cols-3 gap-4">
          <FormField label="Proprietor/Owner Name" name="ownerName" required>
            <input
              type="text"
              name="ownerName"
              value={displayData.ownerName || ''}
              onChange={handleChange}
              disabled={!isEditing}
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none disabled:bg-slate-50 disabled:text-slate-600"
            />
          </FormField>

          <FormField label="Mobile Number" name="mobile" required>
            <div className="space-y-2">
              <div className="flex items-center gap-2">
                <input
                  type="tel"
                  name="mobile"
                  inputMode="numeric"
                  maxLength={10}
                  value={displayData.mobile || ''}
                  onChange={handleChange}
                  disabled={!isEditing || isNewMobileVerified}
                  placeholder="10-digit mobile number"
                  className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none font-mono disabled:bg-slate-50 disabled:text-slate-600"
                />

                {isEditing && isMobileChanged && !isNewMobileVerified && (
                  <button
                    type="button"
                    onClick={handleVerifyNewNumber}
                    disabled={isSending || !isValidNewMobile}
                    className="inline-flex items-center gap-1.5 px-3 py-2 rounded-xl text-xs font-bold bg-[#0F766E] hover:bg-[#115E59] text-white disabled:opacity-50 whitespace-nowrap cursor-pointer"
                  >
                    {isSending ? (
                      <>
                        <Loader2 className="w-3.5 h-3.5 animate-spin" />
                        <span>Sending...</span>
                      </>
                    ) : (
                      <>
                        <ShieldCheck className="w-3.5 h-3.5" />
                        <span>{isOtpSent ? 'OTP Sent' : 'Verify New Number'}</span>
                      </>
                    )}
                  </button>
                )}

                {isEditing && isNewMobileVerified && (
                  <span className="inline-flex items-center gap-1 px-2.5 py-1.5 rounded-xl bg-emerald-50 border border-emerald-200 text-[#15803D] text-xs font-bold whitespace-nowrap">
                    <CheckCircle2 className="w-3.5 h-3.5" />
                    <span>Verified</span>
                  </span>
                )}
              </div>

              {isEditing && isMobileChanged && !isNewMobileVerified && !isOtpSent && (
                <p className="text-[11px] text-amber-700 font-medium">
                  Mobile number changed. Verify the new number via OTP before saving.
                </p>
              )}

              {phoneValidationError && (
                <div className="flex items-center gap-1.5 text-xs text-red-600 font-semibold">
                  <AlertCircle className="w-3.5 h-3.5 flex-shrink-0" />
                  <span>{phoneValidationError}</span>
                </div>
              )}

              {otpError && (
                <div className="flex items-center gap-1.5 text-xs text-red-600 font-semibold">
                  <AlertCircle className="w-3.5 h-3.5 flex-shrink-0" />
                  <span>{otpError}</span>
                </div>
              )}

              {statusMessage && !otpError && (
                <div className="flex items-center gap-1.5 text-xs text-[#15803D] font-semibold">
                  <CheckCircle2 className="w-3.5 h-3.5 flex-shrink-0" />
                  <span>{statusMessage}</span>
                </div>
              )}

              {phoneSuccessBanner && !isEditing && (
                <div className="flex items-center gap-1.5 text-xs text-[#15803D] font-semibold">
                  <CheckCircle2 className="w-3.5 h-3.5 flex-shrink-0" />
                  <span>{phoneSuccessBanner}</span>
                </div>
              )}

              {isEditing && isMobileChanged && isOtpSent && !isNewMobileVerified && (
                <div className="p-3 rounded-xl bg-teal-50/60 border border-teal-200 space-y-2.5">
                  <div className="flex items-center justify-between text-[11px] font-semibold text-slate-700">
                    <span>Enter 6-digit OTP sent to +91 {currentMobile}</span>
                    {demoOtp && (
                      <span className="px-2 py-0.5 rounded bg-amber-100 text-amber-900 font-mono">
                        Demo OTP: {demoOtp}
                      </span>
                    )}
                  </div>

                  <div className="flex items-center gap-2">
                    <input
                      type="text"
                      inputMode="numeric"
                      maxLength={6}
                      value={otpCode}
                      onChange={(e) => {
                        setOtpCode(e.target.value.replace(/\D/g, '').slice(0, 6));
                        if (otpError) setOtpError('');
                      }}
                      placeholder="6-digit OTP"
                      className="w-36 px-3 py-1.5 text-sm rounded-lg border border-[#CBD5E1] bg-white font-mono tracking-widest focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none"
                    />
                    <button
                      type="button"
                      onClick={handleConfirmOtp}
                      disabled={isVerifying || otpCode.length !== 6}
                      className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-bold bg-[#0F766E] hover:bg-[#115E59] text-white disabled:opacity-50 cursor-pointer"
                    >
                      {isVerifying ? (
                        <>
                          <Loader2 className="w-3.5 h-3.5 animate-spin" />
                          <span>Verifying...</span>
                        </>
                      ) : (
                        <span>Verify OTP</span>
                      )}
                    </button>
                  </div>

                  <div className="flex items-center justify-between text-[11px] text-slate-600">
                    <span>OTP expires in 5 minutes.</span>
                    {canResend ? (
                      <button
                        type="button"
                        onClick={handleResendOtp}
                        disabled={isSending}
                        className="inline-flex items-center gap-1 font-bold text-[#0F766E] hover:underline cursor-pointer"
                      >
                        <RefreshCw className="w-3 h-3" />
                        <span>Resend OTP</span>
                      </button>
                    ) : (
                      <span className="font-mono font-semibold">Resend in {timer}s</span>
                    )}
                  </div>
                </div>
              )}
            </div>
          </FormField>

          <FormField label="Email Address" name="email">
            <input
              type="email"
              name="email"
              value={displayData.email || ''}
              onChange={handleChange}
              disabled={!isEditing}
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none disabled:bg-slate-50 disabled:text-slate-600"
            />
          </FormField>
        </div>
      </div>

      {/* 3. Principal Place of Business (Independent Location Editing) */}
      <div className="bg-white p-5 sm:p-6 rounded-2xl border border-[#E2E8F0] shadow-xs space-y-4">
        <div className="flex flex-wrap items-center justify-between gap-2 pb-2 border-b border-[#E2E8F0]">
          <div className="flex items-center gap-2">
            <MapPin className="w-4 h-4 text-[#0F766E]" />
            <h3 className="text-xs sm:text-sm font-bold uppercase tracking-wider text-[#0F766E]">
              3. Principal Place of Business
            </h3>
          </div>

          {!isEditingLocation && (
            <button
              type="button"
              disabled={isEditing}
              title={
                isEditing
                  ? 'Save or cancel general Profile edits before editing Business Location.'
                  : 'Edit Principal Place of Business independently'
              }
              onClick={handleStartEditLocation}
              className="inline-flex items-center gap-1.5 px-3 py-1.5 rounded-xl text-xs font-semibold bg-[#0F766E] text-white hover:bg-[#115E59] disabled:opacity-50 disabled:cursor-not-allowed shadow-2xs cursor-pointer"
            >
              <Edit2 className="w-3.5 h-3.5" />
              <span>Edit Location</span>
            </button>
          )}
        </div>

        {locationSuccess && (
          <div className="p-3 rounded-xl bg-emerald-50 border border-emerald-200 text-[#15803D] text-xs font-bold flex items-center gap-2">
            <CheckCircle2 className="w-4 h-4 flex-shrink-0" />
            <span>{locationSuccess}</span>
          </div>
        )}

        {locationError && (
          <div
            role="alert"
            className="p-3 rounded-xl bg-red-50 border border-red-200 text-red-700 text-xs font-bold flex items-center gap-2"
          >
            <AlertCircle className="w-4 h-4 flex-shrink-0" />
            <span>{locationError}</span>
          </div>
        )}

        <GpsLocationPicker
          portal="middleman"
          title="Business Location"
          latitude={validMapLat}
          longitude={validMapLng}
          disabled={!isEditingLocation}
          disabledHint="Click Edit Location to adjust the map pin, search an address, or detect your current location."
          onLocationResolved={(lat, lng, resolved) => {
            if (!isEditingLocation) return;
            suppressNextSearchRef.current = true;
            setShowSuggestions(false);
            setSuggestions([]);
            setSearchNotice('');
            setLocationError('');
            setLocationData((prev) => ({
              ...prev,
              latitude: lat !== null && lat !== undefined ? String(lat) : prev.latitude,
              longitude: lng !== null && lng !== undefined ? String(lng) : prev.longitude,
              ...(resolved
                ? {
                    businessAddress: resolved.address || prev.businessAddress,
                    village:
                      resolved.village ||
                      resolved.locality ||
                      resolved.area ||
                      resolved.city ||
                      prev.village,
                    mandal: resolved.mandal || prev.mandal,
                    district: resolved.district || prev.district,
                    state: resolved.state || prev.state,
                    pinCode: resolved.pinCode || prev.pinCode,
                    country: resolved.country || prev.country || 'India',
                  }
                : {}),
            }));
          }}
        />

        {/* Premises/Yard Address with Forward Geocoding Autocomplete */}
        <div ref={addressContainerRef} className="relative">
          <FormField label="Premises/Yard Address" name="businessAddress">
            <div className="relative flex items-center gap-2">
              <div className="relative flex-1">
                <input
                  type="text"
                  name="businessAddress"
                  value={displayLocation.businessAddress || ''}
                  onChange={handleLocationFieldChange}
                  onFocus={() => {
                    if (isEditingLocation && suggestions.length > 0) {
                      setShowSuggestions(true);
                    }
                  }}
                  disabled={!isEditingLocation}
                  placeholder={
                    isEditingLocation
                      ? 'Search market yard, street, village, or full business address...'
                      : 'No business address set'
                  }
                  autoComplete="off"
                  className="w-full px-3 py-2 pr-9 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none disabled:bg-slate-50 disabled:text-slate-600"
                />
                {isEditingLocation && isSearchingAddress && (
                  <Loader2 className="w-4 h-4 text-[#0F766E] animate-spin absolute right-3 top-1/2 -translate-y-1/2 pointer-events-none" />
                )}
                {isEditingLocation &&
                  !isSearchingAddress &&
                  displayLocation.businessAddress && (
                    <button
                      type="button"
                      onClick={() => {
                        suppressNextSearchRef.current = true;
                        setLocationData((prev) => ({
                          ...prev,
                          businessAddress: '',
                        }));
                        setSuggestions([]);
                        setShowSuggestions(false);
                        setSearchNotice('');
                      }}
                      aria-label="Clear address"
                      className="absolute right-2.5 top-1/2 -translate-y-1/2 text-slate-400 hover:text-slate-600 cursor-pointer"
                    >
                      <X className="w-3.5 h-3.5" />
                    </button>
                  )}
              </div>

              {isEditingLocation && (
                <button
                  type="button"
                  onClick={handleManualAddressSearch}
                  disabled={isSearchingAddress}
                  className="inline-flex items-center gap-1.5 px-3 py-2 rounded-xl text-xs font-semibold border border-[#0F766E] text-[#0F766E] hover:bg-teal-50 disabled:opacity-50 whitespace-nowrap cursor-pointer"
                >
                  <Search className="w-3.5 h-3.5" />
                  <span>Search</span>
                </button>
              )}
            </div>
          </FormField>

          {isEditingLocation && showSuggestions && suggestions.length > 0 && (
            <ul
              role="listbox"
              aria-label="Address suggestions"
              className="absolute left-0 right-0 mt-1 max-h-60 overflow-y-auto rounded-xl border border-slate-200 bg-white shadow-lg z-30 divide-y divide-slate-100"
            >
              {suggestions.map((item, idx) => (
                <li key={`${item.latitude}-${item.longitude}-${idx}`}>
                  <button
                    type="button"
                    onClick={() => handleSelectSuggestion(item)}
                    className="w-full text-left px-3.5 py-2.5 hover:bg-teal-50/70 transition-colors flex items-start gap-2.5 cursor-pointer"
                  >
                    <MapPin className="w-4 h-4 text-[#0F766E] shrink-0 mt-0.5" />
                    <div className="min-w-0 flex-1">
                      <p className="text-xs font-medium text-slate-800 line-clamp-2">
                        {item.address}
                      </p>
                      <p className="text-[11px] text-slate-500 mt-0.5 truncate">
                        {[item.village, item.mandal, item.district, item.state, item.pinCode]
                          .filter(Boolean)
                          .join(', ')}
                      </p>
                    </div>
                  </button>
                </li>
              ))}
            </ul>
          )}

          {isEditingLocation && searchNotice && (
            <p className="mt-1 text-[11px] text-amber-700 font-medium">
              {searchNotice}
            </p>
          )}
        </div>

        {/* Structured Address Fields */}
        <div className="grid grid-cols-1 sm:grid-cols-3 gap-3.5">
          <FormField label="Village/Area" name="village">
            <input
              type="text"
              name="village"
              value={displayLocation.village || ''}
              onChange={handleLocationFieldChange}
              disabled={!isEditingLocation}
              placeholder="Village or locality"
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none disabled:bg-slate-50 disabled:text-slate-600"
            />
          </FormField>

          <FormField label="Mandal/Taluk" name="mandal">
            <input
              type="text"
              name="mandal"
              value={displayLocation.mandal || ''}
              onChange={handleLocationFieldChange}
              disabled={!isEditingLocation}
              placeholder="Mandal or Taluk"
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none disabled:bg-slate-50 disabled:text-slate-600"
            />
          </FormField>

          <FormField label="District" name="district">
            <input
              type="text"
              name="district"
              value={displayLocation.district || ''}
              onChange={handleLocationFieldChange}
              disabled={!isEditingLocation}
              placeholder="District"
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none disabled:bg-slate-50 disabled:text-slate-600"
            />
          </FormField>
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-3 gap-3.5">
          <FormField label="State" name="state">
            <input
              type="text"
              name="state"
              value={displayLocation.state || ''}
              onChange={handleLocationFieldChange}
              disabled={!isEditingLocation}
              placeholder="State"
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none disabled:bg-slate-50 disabled:text-slate-600"
            />
          </FormField>

          <FormField label="PIN Code" name="pinCode">
            <input
              type="text"
              name="pinCode"
              inputMode="numeric"
              maxLength={6}
              value={displayLocation.pinCode || ''}
              onChange={handleLocationFieldChange}
              disabled={!isEditingLocation}
              placeholder="6-digit PIN Code"
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none font-mono disabled:bg-slate-50 disabled:text-slate-600"
            />
          </FormField>

          <FormField label="Country" name="country">
            <input
              type="text"
              name="country"
              value={displayLocation.country || ''}
              onChange={handleLocationFieldChange}
              disabled={!isEditingLocation}
              placeholder="Country"
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none disabled:bg-slate-50 disabled:text-slate-600"
            />
          </FormField>
        </div>

        <div className="grid grid-cols-1 sm:grid-cols-2 gap-3.5">
          <FormField label="Latitude" name="latitude">
            <input
              type="text"
              name="latitude"
              inputMode="decimal"
              value={displayLocation.latitude || ''}
              onChange={handleLocationFieldChange}
              disabled={!isEditingLocation}
              placeholder="e.g. 16.306700"
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none font-mono disabled:bg-slate-50 disabled:text-slate-600"
            />
          </FormField>

          <FormField label="Longitude" name="longitude">
            <input
              type="text"
              name="longitude"
              inputMode="decimal"
              value={displayLocation.longitude || ''}
              onChange={handleLocationFieldChange}
              disabled={!isEditingLocation}
              placeholder="e.g. 80.436500"
              className="w-full px-3 py-2 text-xs sm:text-sm rounded-xl border border-[#E2E8F0] focus:border-[#0F766E] focus:ring-2 focus:ring-[#0F766E]/15 outline-none font-mono disabled:bg-slate-50 disabled:text-slate-600"
            />
          </FormField>
        </div>

        {/* Dedicated Save Location / Cancel Controls */}
        {isEditingLocation && (
          <div className="flex flex-wrap items-center justify-end gap-3 pt-2 border-t border-[#E2E8F0]">
            <button
              type="button"
              onClick={handleCancelLocation}
              disabled={isSavingLocation}
              className="px-4 py-2 rounded-xl text-xs sm:text-sm font-semibold border border-[#E2E8F0] hover:bg-slate-50 text-[#1F2937] disabled:opacity-50 cursor-pointer"
            >
              Cancel
            </button>
            <button
              type="button"
              onClick={handleSaveLocationClick}
              disabled={isSavingLocation}
              className="inline-flex items-center gap-1.5 px-5 py-2 rounded-xl text-xs sm:text-sm font-bold bg-[#0F766E] hover:bg-[#115E59] text-white shadow-md shadow-[#0F766E]/20 disabled:opacity-50 cursor-pointer"
            >
              {isSavingLocation ? (
                <>
                  <Loader2 className="w-3.5 h-3.5 animate-spin" />
                  <span>Saving Location...</span>
                </>
              ) : (
                <span>Save Location</span>
              )}
            </button>
          </div>
        )}
      </div>

      {/* 4. Optional Bank Settlement Details */}
      <div className="bg-white p-5 sm:p-6 rounded-2xl border border-[#E2E8F0] shadow-xs">
        <BankDetails
          data={displayData.bankDetails || {}}
          onChange={handleBankChange}
          disabled={!isEditing}
          upiError={upiValidationError}
        />
      </div>

      {/* Footer Form Controls (shown only when editing general profile) */}
      {isEditing && (
        <div className="flex items-center justify-end gap-3 pt-2">
          <button
            type="button"
            onClick={handleCancel}
            disabled={isSaving}
            className="px-5 py-2.5 rounded-xl text-xs sm:text-sm font-semibold border border-[#E2E8F0] hover:bg-slate-50 text-[#1F2937] cursor-pointer"
          >
            Cancel
          </button>
          <button
            type="submit"
            disabled={isSaving || (isMobileChanged && !isNewMobileVerified)}
            className="px-6 py-2.5 rounded-xl text-xs sm:text-sm font-bold bg-[#0F766E] hover:bg-[#115E59] text-white shadow-md shadow-[#0F766E]/20 disabled:opacity-50 cursor-pointer"
          >
            {isSaving ? 'Saving...' : 'Save Profile Changes'}
          </button>
        </div>
      )}
    </form>
  );
};

export default ProfileForm;
