using System.ComponentModel.DataAnnotations;

namespace AgriPurchaseBilling.Application.DTOs
{
    public class MiddlemanProfileDto
    {
        public long Id { get; set; }
        public long UserId { get; set; }
        public string MiddlemanPortalId { get; set; } = string.Empty;
        public string? BusinessLogoUrl { get; set; }
        public string RegisteredBusinessName { get; set; } = string.Empty;
        public string? RegistrationLicenseNo { get; set; }
        public string? Gstin { get; set; }
        public string OwnerName { get; set; } = string.Empty;
        public string Mobile { get; set; } = string.Empty;
        public string? Email { get; set; }
        public string? PremisesAddress { get; set; }
        public string? VillageArea { get; set; }
        public string? Mandal { get; set; }
        public string? District { get; set; }
        public string? State { get; set; }
        public string? PinCode { get; set; }
        public string? Country { get; set; }
        public decimal? Latitude { get; set; }
        public decimal? Longitude { get; set; }
        public string? AccountHolderName { get; set; }
        public string? BankName { get; set; }
        public string? AccountNumber { get; set; }
        public string? IfscCode { get; set; }
        public string? BranchName { get; set; }
        public string? UpiId { get; set; }
        public string? UpiQrData { get; set; }
        public string? UpiQrImageBase64 { get; set; }
        public bool IsUpiAvailable { get; set; }
        public bool IsBankTransferAvailable { get; set; }
        public string Name => OwnerName;
        public string Role => "Middleman";
        public string UserType => "Middleman";
        public string Status { get; set; } = "Active";
        public DateTime RegistrationDate => CreatedAt;
        public DateTime CreatedAt { get; set; }
        public DateTime UpdatedAt { get; set; }
    }

    public class MiddlemanProfileQueryDto
    {
        public string? Search { get; set; }
        public string? District { get; set; } = "ALL";
        public string? State { get; set; } = "ALL";
        public string? Status { get; set; } = "ALL";
        public int Page { get; set; } = 1;
        public int PageSize { get; set; } = 10;
    }

    public class MiddlemanProfilePageDto
    {
        public List<MiddlemanProfileDto> Items { get; set; } = new();
        public int TotalItems { get; set; }
        public int Page { get; set; }
        public int PageSize { get; set; }
        public int TotalPages => PageSize > 0 ? (int)Math.Ceiling((double)TotalItems / PageSize) : 0;
    }

    public class UpdateMiddlemanProfileRequest : IValidatableObject
    {
        /// <summary>
        /// When true, updates ONLY Principal Place of Business fields (address, village, mandal,
        /// district, state, PIN code, country, latitude, longitude) without altering business
        /// identity, owner/contact details, or bank details.
        /// </summary>
        public bool LocationOnly { get; set; }

        [StringLength(150)]
        public string? RegisteredBusinessName { get; set; }

        public string? BusinessLogoUrl { get; set; }

        [StringLength(100)] public string? RegistrationLicenseNo { get; set; }
        [StringLength(15)] public string? Gstin { get; set; }
        [StringLength(100)] public string? OwnerName { get; set; }
        [RegularExpression(@"^[0-9]{10}$", ErrorMessage = "Mobile must contain exactly 10 digits.")]
        public string? Mobile { get; set; }
        [EmailAddress, StringLength(100)] public string? Email { get; set; }
        [StringLength(500)] public string? PremisesAddress { get; set; }
        [StringLength(100)] public string? VillageArea { get; set; }
        [StringLength(100)] public string? Mandal { get; set; }
        [StringLength(100)] public string? District { get; set; }
        [StringLength(100)] public string? State { get; set; }
        [RegularExpression(@"^[0-9]{6}$", ErrorMessage = "PIN code must contain exactly 6 digits.")]
        public string? PinCode { get; set; }
        [StringLength(100)] public string? Country { get; set; }
        public decimal? Latitude { get; set; }
        public decimal? Longitude { get; set; }
        [StringLength(150)] public string? AccountHolderName { get; set; }
        [StringLength(100)] public string? BankName { get; set; }
        [StringLength(34)] public string? AccountNumber { get; set; }
        [RegularExpression(@"^[A-Za-z]{4}0[A-Za-z0-9]{6}$", ErrorMessage = "Invalid IFSC code.")]
        public string? IfscCode { get; set; }
        [StringLength(100)] public string? BranchName { get; set; }

        /// <summary>
        /// Optional UPI ID (VPA). When null, the middleman's previously saved UPI ID is preserved.
        /// Pass an empty string ("") to clear the saved UPI ID. Ignored when LocationOnly is true.
        /// </summary>
        [StringLength(255, ErrorMessage = "UPI ID cannot exceed 255 characters.")]
        public string? UpiId { get; set; }

        public IEnumerable<ValidationResult> Validate(ValidationContext validationContext)
        {
            if (!LocationOnly)
            {
                if (string.IsNullOrWhiteSpace(RegisteredBusinessName))
                    yield return new ValidationResult("Registered Business Name is required.", new[] { nameof(RegisteredBusinessName) });
                if (string.IsNullOrWhiteSpace(OwnerName))
                    yield return new ValidationResult("Owner Name is required.", new[] { nameof(OwnerName) });
                if (string.IsNullOrWhiteSpace(Mobile))
                    yield return new ValidationResult("Mobile number is required.", new[] { nameof(Mobile) });
            }

            if (Latitude.HasValue != Longitude.HasValue)
            {
                yield return new ValidationResult("Both latitude and longitude must be provided together.", new[] { nameof(Latitude), nameof(Longitude) });
            }

            if (Latitude.HasValue && (Latitude.Value < -90m || Latitude.Value > 90m))
            {
                yield return new ValidationResult("Latitude must be between -90 and 90.", new[] { nameof(Latitude) });
            }

            if (Longitude.HasValue && (Longitude.Value < -180m || Longitude.Value > 180m))
            {
                yield return new ValidationResult("Longitude must be between -180 and 180.", new[] { nameof(Longitude) });
            }

            if (Latitude.HasValue && Longitude.HasValue && Latitude.Value == 0m && Longitude.Value == 0m)
            {
                yield return new ValidationResult("Invalid GPS coordinates (0, 0).", new[] { nameof(Latitude), nameof(Longitude) });
            }
        }
    }
}

/// <summary>Request an OTP for changing the authenticated Middleman's mobile number.</summary>
public class SendMiddlemanMobileChangeOtpRequest
{
    [Required]
    [RegularExpression(@"^[0-9]{10}$", ErrorMessage = "Mobile must contain exactly 10 digits.")]
    public string NewMobile { get; set; } = string.Empty;
}

/// <summary>Verify the OTP sent to the new mobile number.</summary>
public class VerifyMiddlemanMobileChangeOtpRequest
{
    [Required]
    [RegularExpression(@"^[0-9]{10}$", ErrorMessage = "Mobile must contain exactly 10 digits.")]
    public string NewMobile { get; set; } = string.Empty;

    [Required]
    [RegularExpression(@"^[0-9]{6}$", ErrorMessage = "OTP must contain exactly 6 digits.")]
    public string Otp { get; set; } = string.Empty;
}

public class MiddlemanUpiDetailsDto
{
    public long MiddlemanUserId { get; set; }
    public string SellerName { get; set; } = string.Empty;
    public string? UpiId { get; set; }
    public string? UpiQrData { get; set; }
    public string? UpiQrImageBase64 { get; set; }
    public bool IsUpiAvailable { get; set; }
    public DateTime? LastUpdatedAt { get; set; }
}

public class MiddlemanBankDetailsDto
{
    public long MiddlemanUserId { get; set; }
    public string SellerName { get; set; } = string.Empty;
    public string? AccountHolderName { get; set; }
    public string? BankName { get; set; }
    public string? BranchName { get; set; }
    public string? AccountNumber { get; set; }
    public bool IsMasked { get; set; } = true;
    public string? IfscCode { get; set; }
    public string? UpiId { get; set; }
    public string? UpiQrData { get; set; }
    public string? UpiQrImageBase64 { get; set; }
    public bool IsUpiAvailable { get; set; }
    public bool IsBankTransferAvailable { get; set; }
    public DateTime? LastUpdatedAt { get; set; }
}

public class UpdateMiddlemanUpiRequest
{
    [StringLength(255, ErrorMessage = "UPI ID cannot exceed 255 characters.")]
    public string? UpiId { get; set; }
}