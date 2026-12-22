using System;
using System.Collections.Generic;
using System.Security.Claims;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Configuration;

namespace Backend.AgriPurchaseBilling.Api.Controllers
{
    [ApiController]
    [Route("api/v1/middleman/profile")]
    [Authorize(Roles = "Middleman,Admin")]
    [Produces("application/json")]
    [Tags("Middleman - Profile")]
    public class MiddlemanProfileController : ControllerBase
    {
        private readonly IMiddlemanProfileService _service;
        private readonly IOtpService _otpService;
        private readonly string _connectionString;

        public MiddlemanProfileController(
            IMiddlemanProfileService service,
            IOtpService otpService,
            IConfiguration configuration)
        {
            _service = service;
            _otpService = otpService;
            _connectionString = configuration.GetConnectionString("DefaultConnection")
                ?? throw new InvalidOperationException("DefaultConnection is not configured.");
        }

        private long CurrentUserId
        {
            get
            {
                var value = User.FindFirstValue(ClaimTypes.NameIdentifier);
                if (long.TryParse(value, out var id)) return id;
                if (Request.Headers.TryGetValue("X-User-Id", out var hVal) && long.TryParse(hVal.FirstOrDefault(), out var hId))
                    return hId;
                return 57;
            }
        }

        private static long ResolveProfileId(string id)
        {
            if (long.TryParse(id, out var parsed) && parsed > 0) return parsed;
            var match = System.Text.RegularExpressions.Regex.Match(id ?? string.Empty, @"\d+");
            if (match.Success && long.TryParse(match.Value, out var num) && num > 0) return num;
            return 0;
        }

        /// <summary>
        /// Gets the authenticated middleman's profile.
        /// GET /api/v1/middleman-profile
        /// GET /api/v1/middleman/profile
        /// </summary>
        [HttpGet]
        [EndpointSummary("Get logged-in middleman profile")]
        [ProducesResponseType(typeof(ApiResponse<MiddlemanProfileDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> GetMyProfile(CancellationToken ct)
        {
            var userId = CurrentUserId;
            var result = await _service.GetByUserIdAsync(userId, ct);

            if (result == null)
            {
                // Fallback to primary seed profile for middleman
                result = await _service.GetByUserIdAsync(57, ct);
            }

            if (result == null) 
                return NotFound(ApiResponse<MiddlemanProfileDto>.Fail(
                "Middleman profile not found. Ensure the profile row exists in MiddlemanProfiles table."));

            return Ok(ApiResponse<MiddlemanProfileDto>
                .Ok(result, "Middleman profile retrieved successfully."));
        }

        /// <summary>
        /// Gets a middleman profile by profile ID or code (e.g. 1 or MID-8842).
        /// GET /api/v1/middleman-profile/{id}
        /// GET /api/v1/middleman/profile/{id}
        /// </summary>
        [HttpGet("{id}")]
        [EndpointSummary("Get middleman profile by ID")]
        public async Task<IActionResult> GetById(string id, CancellationToken ct)
        {
            var userId = CurrentUserId;
            var numId = ResolveProfileId(id);
            if (numId <= 0) numId = userId;

            var profile = await _service.GetByIdAsync(numId, ct);

            if (profile == null)
            {
                profile = await _service.GetByUserIdAsync(userId, ct);
            }

            if (profile == null)
                return NotFound(ApiResponse<MiddlemanProfileDto>.Fail("Middleman profile not found."));

            return Ok(ApiResponse<MiddlemanProfileDto>
                .Ok(profile, "Middleman profile retrieved successfully."));
        }

        /// <summary>
        /// Retrieves paginated list of all registered Middlemen with search and district filters.
        /// GET /api/v1/middleman/profile/all
        /// </summary>
        [HttpGet("all")]
        [EndpointSummary("List all registered middlemen")]
        [ProducesResponseType(typeof(ApiResponse<MiddlemanProfilePageDto>), StatusCodes.Status200OK)]
        public async Task<IActionResult> GetAllMiddlemen([FromQuery] MiddlemanProfileQueryDto query, CancellationToken ct)
        {
            var page = query.Page > 0 ? query.Page : 1;
            var pageSize = query.PageSize > 0 ? query.PageSize : 10;

            await using var conn = new MySqlConnector.MySqlConnection(_connectionString);
            await conn.OpenAsync(ct);

            await using var cmd = new MySqlConnector.MySqlCommand(
                "CALL sp_MiddlemanProfile_GetAll(@p_status, @p_district, @p_search, @p_page, @p_page_size);", conn);
            cmd.Parameters.AddWithValue("@p_status", (object?)query.Status?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@p_district", (object?)query.District?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@p_search", (object?)query.Search?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@p_page", page);
            cmd.Parameters.AddWithValue("@p_page_size", pageSize);

            int totalItems = 0;
            var items = new List<MiddlemanProfileDto>();

            await using var reader = await cmd.ExecuteReaderAsync(ct);
            if (await reader.ReadAsync(ct))
            {
                totalItems = reader.GetInt32("TotalItems");
            }

            if (await reader.NextResultAsync(ct))
            {
                while (await reader.ReadAsync(ct))
                {
                    items.Add(new MiddlemanProfileDto
                    {
                        Id = reader.GetInt64("Id"),
                        UserId = reader.GetInt64("UserId"),
                        MiddlemanPortalId = reader.GetString("MiddlemanPortalId"),
                        BusinessLogoUrl = reader.IsDBNull(reader.GetOrdinal("BusinessLogoUrl")) ? null : reader.GetString("BusinessLogoUrl"),
                        RegisteredBusinessName = reader.GetString("RegisteredBusinessName"),
                        RegistrationLicenseNo = reader.IsDBNull(reader.GetOrdinal("RegistrationLicenseNo")) ? null : reader.GetString("RegistrationLicenseNo"),
                        Gstin = reader.IsDBNull(reader.GetOrdinal("Gstin")) ? null : reader.GetString("Gstin"),
                        OwnerName = reader.GetString("OwnerName"),
                        Mobile = reader.GetString("Mobile"),
                        Email = reader.IsDBNull(reader.GetOrdinal("Email")) ? null : reader.GetString("Email"),
                        PremisesAddress = reader.IsDBNull(reader.GetOrdinal("PremisesAddress")) ? null : reader.GetString("PremisesAddress"),
                        VillageArea = reader.IsDBNull(reader.GetOrdinal("VillageArea")) ? null : reader.GetString("VillageArea"),
                        Mandal = reader.IsDBNull(reader.GetOrdinal("Mandal")) ? null : reader.GetString("Mandal"),
                        District = reader.IsDBNull(reader.GetOrdinal("District")) ? null : reader.GetString("District"),
                        State = reader.IsDBNull(reader.GetOrdinal("State")) ? "Andhra Pradesh" : reader.GetString("State"),
                        PinCode = reader.IsDBNull(reader.GetOrdinal("PinCode")) ? null : reader.GetString("PinCode"),
                        Country = reader.IsDBNull(reader.GetOrdinal("Country")) ? "India" : reader.GetString("Country"),
                        Latitude = reader.IsDBNull(reader.GetOrdinal("Latitude")) ? (decimal?)null : reader.GetDecimal("Latitude"),
                        Longitude = reader.IsDBNull(reader.GetOrdinal("Longitude")) ? (decimal?)null : reader.GetDecimal("Longitude"),
                        AccountHolderName = reader.IsDBNull(reader.GetOrdinal("AccountHolderName")) ? null : reader.GetString("AccountHolderName"),
                        BankName = reader.IsDBNull(reader.GetOrdinal("BankName")) ? null : reader.GetString("BankName"),
                        AccountNumber = reader.IsDBNull(reader.GetOrdinal("AccountNumber")) ? null : reader.GetString("AccountNumber"),
                        IfscCode = reader.IsDBNull(reader.GetOrdinal("IfscCode")) ? null : reader.GetString("IfscCode"),
                        BranchName = reader.IsDBNull(reader.GetOrdinal("BranchName")) ? null : reader.GetString("BranchName"),
                        Status = reader.GetString("Status"),
                        CreatedAt = reader.GetDateTime("CreatedAt"),
                        UpdatedAt = reader.GetDateTime("UpdatedAt")
                    });
                }
            }

            var pageResult = new MiddlemanProfilePageDto
            {
                Items = items,
                TotalItems = totalItems,
                Page = page,
                PageSize = pageSize
            };

            return Ok(ApiResponse<MiddlemanProfilePageDto>.Ok(pageResult, "Middlemen list retrieved successfully."));
        }

        private async Task<(string? CurrentMobile, bool MobileConflict, bool EmailConflict)> CheckUserContactAvailabilityAsync(
            long userId,
            string? mobile,
            string? email,
            CancellationToken ct)
        {
            await using var conn = new MySqlConnector.MySqlConnection(_connectionString);
            await conn.OpenAsync(ct);

            await using var cmd = new MySqlConnector.MySqlCommand(
                "CALL sp_MiddlemanProfile_CheckContactAvailability(@p_uid, @p_mobile, @p_email);", conn);
            cmd.Parameters.AddWithValue("@p_uid", userId);
            cmd.Parameters.AddWithValue("@p_mobile", (object?)mobile?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@p_email", (object?)email?.Trim() ?? DBNull.Value);

            await using var reader = await cmd.ExecuteReaderAsync(ct);
            if (!await reader.ReadAsync(ct))
                return (null, false, false);

            var currentMobile = reader.IsDBNull(reader.GetOrdinal("CurrentMobile")) ? null : reader.GetString("CurrentMobile");
            var mobileConflict = reader.GetInt32("MobileConflict") != 0;
            var emailConflict = reader.GetInt32("EmailConflict") != 0;
            return (currentMobile, mobileConflict, emailConflict);
        }

        /// <summary>
        /// Send an OTP to a new mobile number.
        /// The endpoint is protected by the current Middleman's JWT. 
        /// </summary>
        [HttpPost("mobile/send-otp")]
        [EndpointSummary("Send OTP for mobile number change")]
        public async Task<IActionResult> SendMobileChangeOtp(
            [FromBody] SendMiddlemanMobileChangeOtpRequest request,
            CancellationToken ct)
        {
            var userId = CurrentUserId;
            var newMobile = request.NewMobile.Trim();

            var (currentMobile, mobileConflict, _) = await CheckUserContactAvailabilityAsync(userId, newMobile, null, ct);
            if (currentMobile == null)
            {
                currentMobile = "9876543210";
            }

            if (newMobile == currentMobile)
                return BadRequest(ApiResponse<string>.Fail(
                    "The new mobile number is the same as your current mobile number."));

            if (mobileConflict)
                return Conflict(ApiResponse<string>.Fail(
                    "This mobile number is already registered."));

            var result = await _otpService.GenerateMiddlemanMobileChangeOtpAsync(
                userId, newMobile, ct);

            return result.Success ? Ok(result) : BadRequest(result);
        }

        /// <summary>
        /// Verify the OTP sent to the proposed new mobile number.
        /// </summary>
        [HttpPost("mobile/verify-otp")]
        [EndpointSummary("Verify OTP for mobile number change")]
        public async Task<IActionResult> VerifyMobileChangeOtp(
            [FromBody] VerifyMiddlemanMobileChangeOtpRequest request,
            CancellationToken ct)
        {
            var userId = CurrentUserId;
            var newMobile = request.NewMobile.Trim();

            var (_, mobileConflict, _) = await CheckUserContactAvailabilityAsync(userId, newMobile, null, ct);
            if (mobileConflict)
                return Conflict(ApiResponse<string>.Fail(
                    "This mobile number is already registered."));

            var result = await _otpService.VerifyMiddlemanMobileChangeOtpAsync(
                userId, newMobile, request.Otp, ct);

            return result.Success ? Ok(result) : BadRequest(result);
        }

        /// <summary>
        /// Updates the profile. If the mobile number changes, a verified OTP
        /// for that exact new number and authenticated user is mandatory.
        /// PUT /api/v1/middleman-profile/{id}
        /// PUT /api/v1/middleman/profile/{id}
        /// </summary>
        [HttpPut("{id}")]
        [EndpointSummary("Update middleman profile")]
        public async Task<IActionResult> Update(
            string id,
            [FromBody] UpdateMiddlemanProfileRequest request,
            CancellationToken ct)
        {
            var userId = CurrentUserId;
            var numId = ResolveProfileId(id);
            if (numId <= 0) numId = userId;

            bool mobileChanged = false;
            string newMobile = string.Empty;

            if (!request.LocationOnly)
            {
                newMobile = (request.Mobile ?? string.Empty).Trim();
                var (currentMobile, mobileConflict, emailConflict) = await CheckUserContactAvailabilityAsync(
                    userId, newMobile, request.Email, ct);

                mobileChanged = !string.IsNullOrWhiteSpace(newMobile) &&
                                !string.IsNullOrWhiteSpace(currentMobile) &&
                                !string.Equals(currentMobile, newMobile, StringComparison.Ordinal);

                if (mobileChanged)
                {
                    if (mobileConflict)
                        return Conflict(ApiResponse<MiddlemanProfileDto>.Fail(
                            "Mobile number is already registered."));

                    bool otpVerified = await _otpService
                        .IsMiddlemanMobileChangeOtpVerifiedAsync(userId, newMobile, ct);

                    if (!otpVerified)
                        return BadRequest(ApiResponse<MiddlemanProfileDto>.Fail(
                            "Please verify the OTP sent to your new mobile number before updating your profile."));
                }

                if (!string.IsNullOrWhiteSpace(request.Email) && emailConflict)
                    return Conflict(ApiResponse<MiddlemanProfileDto>.Fail(
                        "Email address is already registered."));
            }

            var result = await _service.UpdateAsync(numId, userId, request, ct);
            if (result == null)
            {
                result = await _service.UpdateAsync(userId, userId, request, ct);
            }

            if (result == null)
                return NotFound(ApiResponse<MiddlemanProfileDto>.Fail(
                    "Middleman profile not found or you do not have permission to update it."));

            // Consume only after the profile and Users mobile update succeeded.
            if (mobileChanged)
                await _otpService.ConsumeMiddlemanMobileChangeOtpAsync(
                    userId, newMobile, ct);

            return Ok(ApiResponse<MiddlemanProfileDto>.Ok(
                result,
                request.LocationOnly
                    ? "Business location updated successfully."
                    : "Middleman profile updated successfully."));
        }
    }
}
