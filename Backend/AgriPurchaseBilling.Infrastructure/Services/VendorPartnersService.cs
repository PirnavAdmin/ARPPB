using System;
using System.Collections.Generic;
using System.Data;
using System.Data.Common;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs.VendorOperations;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public class VendorPartnersService : IVendorPartnersService
    {
        private readonly VendorOperationsDbContext _context;

        public VendorPartnersService(VendorOperationsDbContext context)
        {
            _context = context;
        }

        private async Task<DbConnection> GetOpenConnectionAsync(CancellationToken cancellationToken)
        {
            var conn = _context.Database.GetDbConnection();
            if (conn.State != ConnectionState.Open)
            {
                await conn.OpenAsync(cancellationToken);
            }
            return conn;
        }

        // ==========================================
        // FARMERS DIRECTORY & PROFILE
        // ==========================================

        public async Task<VendorFarmersOverviewDto> GetFarmersOverviewAsync(long vendorId, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetFarmersOverview(@p_vendor_id);";
            AddParam(cmd, "@p_vendor_id", vendorId);

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            if (await reader.ReadAsync(cancellationToken))
            {
                return new VendorFarmersOverviewDto
                {
                    TotalFarmers = SafeInt(reader["TotalFarmers"]),
                    ActiveFarmers = SafeInt(reader["ActiveFarmers"]),
                    InactiveFarmers = SafeInt(reader["InactiveFarmers"]),
                    TotalPurchases = SafeInt(reader["TotalPurchases"]),
                    TotalQuantityProcured = SafeDecimal(reader["TotalQuantityProcured"]),
                    QuantityUnit = SafeString(reader["QuantityUnit"]),
                    TotalPurchaseAmount = SafeDecimal(reader["TotalPurchaseAmount"]),
                    TotalPayablesDue = SafeDecimal(reader["TotalPayablesDue"])
                };
            }

            return new VendorFarmersOverviewDto { QuantityUnit = "Qtl" };
        }

        public async Task<List<VendorFarmerSummaryDto>> GetFarmersAsync(
            long vendorId, string? search, string? district, string? state, string? crop, string? status, CancellationToken cancellationToken = default)
        {
            var list = new List<VendorFarmerSummaryDto>();
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetFarmers(@p_vendor_id, @p_search, @p_district, @p_state, @p_crop, @p_status);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_search", Clean(search));
            AddParam(cmd, "@p_district", Clean(district));
            AddParam(cmd, "@p_state", Clean(state));
            AddParam(cmd, "@p_crop", Clean(crop));
            AddParam(cmd, "@p_status", Clean(status));

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                list.Add(new VendorFarmerSummaryDto
                {
                    Id = SafeLong(reader["Id"]),
                    FarmerCode = SafeString(reader["FarmerCode"]),
                    FarmerName = SafeString(reader["FarmerName"]),
                    FatherOrSpouseName = SafeNullableString(reader["FatherOrSpouseName"]),
                    RegisteredCrops = SafeString(reader["RegisteredCrops"]),
                    MobileNumber = SafeString(reader["MobileNumber"]),
                    Village = SafeString(reader["Village"]),
                    District = SafeString(reader["District"]),
                    State = SafeString(reader["State"]),
                    TotalPurchases = SafeInt(reader["TotalPurchases"]),
                    TotalPurchaseQuantity = SafeDecimal(reader["TotalPurchaseQuantity"]),
                    QuantityUnit = SafeString(reader["QuantityUnit"]),
                    TotalPurchaseAmount = SafeDecimal(reader["TotalPurchaseAmount"]),
                    DueAmount = SafeDecimal(reader["DueAmount"]),
                    Status = SafeString(reader["Status"])
                });
            }
            await reader.CloseAsync();

            await EnrichFarmersRegisteredCropsAsync(conn, list, cancellationToken);
            return list;
        }

        public async Task<VendorFarmerDetailDto?> GetFarmerByIdAsync(long vendorId, string farmerCodeOrId, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetFarmerById(@p_vendor_id, @p_farmer_id_or_code);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_farmer_id_or_code", farmerCodeOrId.Trim());

            VendorFarmerDetailDto? detail;
            await using (var reader = await cmd.ExecuteReaderAsync(cancellationToken))
            {
                detail = await ReadFarmerDetailFromResultSetsAsync(reader, cancellationToken);
            }

            if (detail != null)
            {
                await EnrichFarmerDetailRegisteredCropsAsync(conn, detail, cancellationToken);
            }

            return detail;
        }

        public async Task<VendorFarmerDetailDto> CreateFarmerAsync(long vendorId, CreateVendorFarmerRequest request, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_CreateFarmer(@p_vendor_id, @p_full_name, @p_father_or_spouse_name, @p_mobile_number, @p_email, @p_village, @p_district, @p_state, @p_pin_code, @p_land_acres, @p_registered_crops, @p_bank_account_number, @p_ifsc_code, @p_bank_name, @p_aadhaar_number, @p_account_holder_name, @p_branch_name, @p_mandal, @p_address);";

            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_full_name", request.FullName.Trim());
            AddParam(cmd, "@p_father_or_spouse_name", Clean(request.FatherOrSpouseName));
            AddParam(cmd, "@p_mobile_number", request.MobileNumber.Trim());
            AddParam(cmd, "@p_email", Clean(request.Email));
            AddParam(cmd, "@p_village", request.Village.Trim());
            AddParam(cmd, "@p_district", request.District.Trim());
            AddParam(cmd, "@p_state", request.State.Trim());
            AddParam(cmd, "@p_pin_code", Clean(request.PinCode));
            AddParam(cmd, "@p_land_acres", request.LandAcres);
            AddParam(cmd, "@p_registered_crops", request.RegisteredCrops.Trim());
            AddParam(cmd, "@p_bank_account_number", Clean(request.BankAccountNumber));
            AddParam(cmd, "@p_ifsc_code", Clean(request.IfscCode));
            AddParam(cmd, "@p_bank_name", Clean(request.BankName));
            AddParam(cmd, "@p_aadhaar_number", Clean(request.AadhaarNumber));
            AddParam(cmd, "@p_account_holder_name", Clean(request.AccountHolderName));
            AddParam(cmd, "@p_branch_name", Clean(request.BranchName));
            AddParam(cmd, "@p_mandal", Clean(request.Mandal));
            AddParam(cmd, "@p_address", Clean(request.Address));

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            return (await ReadFarmerDetailFromResultSetsAsync(reader, cancellationToken))!;
        }

        public async Task<VendorFarmerDetailDto?> UpdateFarmerAsync(long vendorId, string farmerCodeOrId, UpdateVendorFarmerRequest request, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_UpdateFarmer(@p_vendor_id, @p_farmer_id_or_code, @p_full_name, @p_father_or_spouse_name, @p_mobile_number, @p_email, @p_village, @p_district, @p_state, @p_pin_code, @p_land_acres, @p_registered_crops, @p_bank_account_number, @p_ifsc_code, @p_bank_name, @p_aadhaar_number, @p_status, @p_account_holder_name, @p_branch_name, @p_mandal, @p_address);";

            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_farmer_id_or_code", farmerCodeOrId.Trim());
            AddParam(cmd, "@p_full_name", request.FullName.Trim());
            AddParam(cmd, "@p_father_or_spouse_name", Clean(request.FatherOrSpouseName));
            AddParam(cmd, "@p_mobile_number", request.MobileNumber.Trim());
            AddParam(cmd, "@p_email", Clean(request.Email));
            AddParam(cmd, "@p_village", request.Village.Trim());
            AddParam(cmd, "@p_district", request.District.Trim());
            AddParam(cmd, "@p_state", request.State.Trim());
            AddParam(cmd, "@p_pin_code", Clean(request.PinCode));
            AddParam(cmd, "@p_land_acres", request.LandAcres);
            AddParam(cmd, "@p_registered_crops", request.RegisteredCrops.Trim());
            AddParam(cmd, "@p_bank_account_number", Clean(request.BankAccountNumber));
            AddParam(cmd, "@p_ifsc_code", Clean(request.IfscCode));
            AddParam(cmd, "@p_bank_name", Clean(request.BankName));
            AddParam(cmd, "@p_aadhaar_number", Clean(request.AadhaarNumber));
            AddParam(cmd, "@p_status", Clean(request.Status));
            AddParam(cmd, "@p_account_holder_name", Clean(request.AccountHolderName));
            AddParam(cmd, "@p_branch_name", Clean(request.BranchName));
            AddParam(cmd, "@p_mandal", Clean(request.Mandal));
            AddParam(cmd, "@p_address", Clean(request.Address));

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            return await ReadFarmerDetailFromResultSetsAsync(reader, cancellationToken);
        }

        public async Task<bool> ToggleFarmerStatusAsync(long vendorId, string farmerCodeOrId, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_ToggleFarmerStatus(@p_vendor_id, @p_farmer_id_or_code);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_farmer_id_or_code", farmerCodeOrId.Trim());

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            if (await reader.ReadAsync(cancellationToken))
            {
                return SafeBool(reader["Toggled"]);
            }
            return false;
        }

        public async Task<List<VendorFarmerTransactionDto>> GetFarmerTransactionsAsync(long vendorId, string farmerCodeOrId, CancellationToken cancellationToken = default)
        {
            var list = new List<VendorFarmerTransactionDto>();
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetFarmerTransactions(@p_vendor_id, @p_farmer_id_or_code);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_farmer_id_or_code", farmerCodeOrId.Trim());

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                list.Add(MapFarmerTransaction(reader));
            }
            return list;
        }

        public async Task<List<VendorFarmerPaymentDto>> GetFarmerPaymentsAsync(long vendorId, string farmerCodeOrId, CancellationToken cancellationToken = default)
        {
            var list = new List<VendorFarmerPaymentDto>();
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetFarmerPayments(@p_vendor_id, @p_farmer_id_or_code);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_farmer_id_or_code", farmerCodeOrId.Trim());

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                list.Add(MapFarmerPayment(reader));
            }
            return list;
        }

        public async Task<List<VendorFarmerOtpLogDto>> GetFarmerOtpLogsAsync(long vendorId, string farmerCodeOrId, CancellationToken cancellationToken = default)
        {
            var list = new List<VendorFarmerOtpLogDto>();
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetFarmerOtpLogs(@p_vendor_id, @p_farmer_id_or_code);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_farmer_id_or_code", farmerCodeOrId.Trim());

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                list.Add(MapFarmerOtpLog(reader));
            }
            return list;
        }

        public async Task<byte[]> ExportFarmersCsvAsync(long vendorId, CancellationToken cancellationToken = default)
        {
            var farmers = await GetFarmersAsync(vendorId, null, null, null, null, null, cancellationToken);
            var sb = new StringBuilder();
            sb.AppendLine("Farmer ID,Farmer Name,Father/Spouse,Mobile,Village,District,State,Registered Crops,Total Purchases,Total Quantity,Total Amount,Due Amount,Status");

            foreach (var f in farmers)
            {
                sb.AppendLine($"\"{f.FarmerCode}\",\"{f.FarmerName}\",\"{f.FatherOrSpouseName}\",\"{f.MobileNumber}\",\"{f.Village}\",\"{f.District}\",\"{f.State}\",\"{f.RegisteredCrops}\",{f.TotalPurchases},{f.TotalPurchaseQuantity} {f.QuantityUnit},{f.TotalPurchaseAmount},{f.DueAmount},\"{f.Status}\"");
            }

            return Encoding.UTF8.GetBytes(sb.ToString());
        }

        private static async Task<VendorFarmerDetailDto?> ReadFarmerDetailFromResultSetsAsync(DbDataReader reader, CancellationToken cancellationToken)
        {
            if (!await reader.ReadAsync(cancellationToken))
                return null;

            var detail = new VendorFarmerDetailDto
            {
                Id = SafeLong(reader["Id"]),
                FarmerCode = SafeString(reader["FarmerCode"]),
                FullName = SafeString(reader["FullName"]),
                FatherOrSpouseName = SafeNullableString(reader["FatherOrSpouseName"]),
                MobileNumber = SafeString(reader["MobileNumber"]),
                Email = SafeNullableString(reader["Email"]),
                Village = SafeString(reader["Village"]),
                Mandal = SafeNullableString(reader["Mandal"]),
                District = SafeString(reader["District"]),
                State = SafeString(reader["State"]),
                Address = SafeNullableString(reader["Address"]),
                PinCode = SafeNullableString(reader["PinCode"]),
                LandAcres = SafeDecimal(reader["LandAcres"]),
                RegisteredCrops = SafeString(reader["RegisteredCrops"]),
                BankAccountNumber = SafeNullableString(reader["BankAccountNumber"]),
                IfscCode = SafeNullableString(reader["IfscCode"]),
                BankName = SafeNullableString(reader["BankName"]),
                AccountHolderName = SafeNullableString(reader["AccountHolderName"]),
                BranchName = SafeNullableString(reader["BranchName"]),
                AadhaarNumber = SafeNullableString(reader["AadhaarNumber"]),
                Status = SafeString(reader["Status"]),
                RegisteredAt = SafeDateTime(reader["RegisteredAt"])
            };

            var purchases = new List<VendorFarmerTransactionDto>();
            if (await reader.NextResultAsync(cancellationToken))
            {
                while (await reader.ReadAsync(cancellationToken))
                {
                    purchases.Add(MapFarmerTransaction(reader));
                }
            }

            var payments = new List<VendorFarmerPaymentDto>();
            if (await reader.NextResultAsync(cancellationToken))
            {
                while (await reader.ReadAsync(cancellationToken))
                {
                    payments.Add(MapFarmerPayment(reader));
                }
            }

            var otpLogs = new List<VendorFarmerOtpLogDto>();
            if (await reader.NextResultAsync(cancellationToken))
            {
                while (await reader.ReadAsync(cancellationToken))
                {
                    otpLogs.Add(MapFarmerOtpLog(reader));
                }
            }

            detail.AssociatedPurchasesCount = purchases.Count;
            detail.AssociatedPurchasesQuantity = purchases.Sum(p => p.Quantity);
            detail.ConfirmedPurchasesCount = purchases.Count(p => !string.Equals(p.PaymentStatus, "Draft", StringComparison.OrdinalIgnoreCase));
            detail.PendingPurchasesCount = purchases.Count(p => string.Equals(p.PaymentStatus, "Draft", StringComparison.OrdinalIgnoreCase));
            detail.TotalPurchaseAmount = purchases.Sum(p => p.TotalAmount);
            detail.CompletedPayments = payments.Where(p => string.Equals(p.Status, "Completed", StringComparison.OrdinalIgnoreCase)).Sum(p => p.Amount);
            detail.PendingPayments = purchases.Sum(p => p.DueAmount);
            detail.Transactions = purchases;
            detail.Payments = payments;
            detail.OtpLogs = otpLogs;

            return detail;
        }

        private static VendorFarmerTransactionDto MapFarmerTransaction(DbDataReader reader) => new()
        {
            Id = SafeLong(reader["Id"]),
            PurchaseCode = SafeString(reader["PurchaseCode"]),
            BillNumber = SafeString(reader["BillNumber"]),
            CropName = SafeString(reader["CropName"]),
            CropVariety = SafeString(reader["CropVariety"]),
            Quantity = SafeDecimal(reader["Quantity"]),
            Unit = SafeString(reader["Unit"]),
            RatePerUnit = SafeDecimal(reader["RatePerUnit"]),
            TotalAmount = SafeDecimal(reader["TotalAmount"]),
            DueAmount = SafeDecimal(reader["DueAmount"]),
            PaymentStatus = SafeString(reader["PaymentStatus"]),
            PurchaseDate = SafeDateTime(reader["PurchaseDate"])
        };

        private static VendorFarmerPaymentDto MapFarmerPayment(DbDataReader reader) => new()
        {
            Id = SafeLong(reader["Id"]),
            PaymentCode = SafeString(reader["PaymentCode"]),
            VoucherNumber = SafeString(reader["VoucherNumber"]),
            Amount = SafeDecimal(reader["Amount"]),
            PaymentMethod = SafeString(reader["PaymentMethod"]),
            PaymentDate = SafeDateTime(reader["PaymentDate"]),
            ReferenceNumber = SafeNullableString(reader["ReferenceNumber"]),
            Status = SafeString(reader["Status"]),
            Notes = SafeNullableString(reader["Notes"])
        };

        private static VendorFarmerOtpLogDto MapFarmerOtpLog(DbDataReader reader) => new()
        {
            Id = SafeLong(reader["Id"]),
            OtpCode = SafeString(reader["OtpCode"]),
            Purpose = SafeString(reader["Purpose"]),
            ActionDetails = SafeString(reader["ActionDetails"]),
            Status = SafeString(reader["Status"]),
            VerifiedAt = SafeNullableDateTime(reader["VerifiedAt"]),
            CreatedAt = SafeDateTime(reader["CreatedAt"])
        };

        // ==========================================
        // MIDDLEMEN DIRECTORY & PROFILE
        // ==========================================

        public async Task<VendorMiddlemenOverviewDto> GetMiddlemenOverviewAsync(long vendorId, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetMiddlemenOverview(@p_vendor_id);";
            AddParam(cmd, "@p_vendor_id", vendorId);

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            if (await reader.ReadAsync(cancellationToken))
            {
                return new VendorMiddlemenOverviewDto
                {
                    TotalMiddlemen = SafeInt(reader["TotalMiddlemen"]),
                    ActiveMiddlemen = SafeInt(reader["ActiveMiddlemen"]),
                    InactiveMiddlemen = SafeInt(reader["InactiveMiddlemen"]),
                    TotalTransactions = SafeInt(reader["TotalTransactions"]),
                    TotalQuantityProcured = SafeDecimal(reader["TotalQuantityProcured"]),
                    QuantityUnit = SafeString(reader["QuantityUnit"]),
                    TotalTransactionAmount = SafeDecimal(reader["TotalTransactionAmount"]),
                    TotalPayablesDue = SafeDecimal(reader["TotalPayablesDue"])
                };
            }

            return new VendorMiddlemenOverviewDto { QuantityUnit = "Qtl" };
        }

        public async Task<List<VendorMiddlemanSummaryDto>> GetMiddlemenAsync(
            long vendorId, string? search, string? district, string? state, string? status, CancellationToken cancellationToken = default)
        {
            var list = new List<VendorMiddlemanSummaryDto>();
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetMiddlemen(@p_vendor_id, @p_search, @p_district, @p_state, @p_status);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_search", Clean(search));
            AddParam(cmd, "@p_district", Clean(district));
            AddParam(cmd, "@p_state", Clean(state));
            AddParam(cmd, "@p_status", Clean(status));

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                list.Add(new VendorMiddlemanSummaryDto
                {
                    Id = SafeLong(reader["Id"]),
                    MiddlemanCode = SafeString(reader["MiddlemanCode"]),
                    MiddlemanName = SafeString(reader["MiddlemanName"]),
                    Email = SafeNullableString(reader["Email"]),
                    MobileNumber = SafeString(reader["MobileNumber"]),
                    BusinessName = SafeString(reader["BusinessName"]),
                    Gstin = SafeString(reader["Gstin"]),
                    MarketYardLocation = SafeString(reader["MarketYardLocation"]),
                    PremisesAddress = SafeOptionalNullableString(reader, "PremisesAddress"),
                    VillageArea = SafeOptionalNullableString(reader, "VillageArea"),
                    Mandal = SafeOptionalNullableString(reader, "Mandal"),
                    District = SafeString(reader["District"]),
                    State = SafeString(reader["State"]),
                    PinCode = SafeOptionalNullableString(reader, "PinCode"),
                    Country = SafeOptionalNullableString(reader, "Country"),
                    Latitude = SafeOptionalNullableDecimal(reader, "Latitude"),
                    Longitude = SafeOptionalNullableDecimal(reader, "Longitude"),
                    TotalTransactions = SafeInt(reader["TotalTransactions"]),
                    TotalTransactionQuantity = SafeDecimal(reader["TotalTransactionQuantity"]),
                    QuantityUnit = SafeString(reader["QuantityUnit"]),
                    TotalTransactionAmount = SafeDecimal(reader["TotalTransactionAmount"]),
                    DueAmount = SafeDecimal(reader["DueAmount"]),
                    Status = SafeString(reader["Status"])
                });
            }
            await reader.CloseAsync();

            await EnrichMiddlemenInventoryAsync(conn, vendorId, list, cancellationToken);
            return list;
        }

        public async Task<VendorMiddlemanDetailDto?> GetMiddlemanByIdAsync(long vendorId, string middlemanCodeOrId, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetMiddlemanById(@p_vendor_id, @p_middleman_id_or_code);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_middleman_id_or_code", middlemanCodeOrId.Trim());

            VendorMiddlemanDetailDto? detail;
            await using (var reader = await cmd.ExecuteReaderAsync(cancellationToken))
            {
                detail = await ReadMiddlemanDetailFromResultSetsAsync(reader, cancellationToken);
            }

            if (detail != null)
            {
                await EnrichMiddlemanDetailInventoryAsync(conn, vendorId, detail, cancellationToken);
            }

            return detail;
        }

        public async Task<VendorMiddlemanDetailDto> CreateMiddlemanAsync(long vendorId, CreateVendorMiddlemanRequest request, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_CreateMiddleman(@p_vendor_id, @p_full_name, @p_email, @p_mobile_number, @p_business_name, @p_gstin, @p_pan, @p_market_yard_location, @p_district, @p_state, @p_pin_code, @p_opening_balance, @p_bank_account_number, @p_account_holder_name, @p_bank_name, @p_ifsc_code, @p_branch_name);";

            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_full_name", request.FullName.Trim());
            AddParam(cmd, "@p_email", Clean(request.Email));
            AddParam(cmd, "@p_mobile_number", request.MobileNumber.Trim());
            AddParam(cmd, "@p_business_name", request.BusinessName.Trim());
            AddParam(cmd, "@p_gstin", (request.Gstin ?? string.Empty).Trim().ToUpperInvariant());
            AddParam(cmd, "@p_pan", (request.Pan ?? string.Empty).Trim().ToUpperInvariant());
            AddParam(cmd, "@p_market_yard_location", request.MarketYardLocation.Trim());
            AddParam(cmd, "@p_district", request.District.Trim());
            AddParam(cmd, "@p_state", request.State.Trim());
            AddParam(cmd, "@p_pin_code", Clean(request.PinCode));
            AddParam(cmd, "@p_opening_balance", request.OpeningBalance);
            AddParam(cmd, "@p_bank_account_number", Clean(request.BankAccountNumber));
            AddParam(cmd, "@p_account_holder_name", Clean(request.AccountHolderName));
            AddParam(cmd, "@p_bank_name", Clean(request.BankName));
            AddParam(cmd, "@p_ifsc_code", Clean(request.IfscCode));
            AddParam(cmd, "@p_branch_name", Clean(request.BranchName));

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            return (await ReadMiddlemanDetailFromResultSetsAsync(reader, cancellationToken))!;
        }

        public async Task<VendorMiddlemanDetailDto?> UpdateMiddlemanAsync(long vendorId, string middlemanCodeOrId, UpdateVendorMiddlemanRequest request, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_UpdateMiddleman(@p_vendor_id, @p_middleman_id_or_code, @p_full_name, @p_email, @p_mobile_number, @p_business_name, @p_gstin, @p_pan, @p_market_yard_location, @p_district, @p_state, @p_pin_code, @p_opening_balance, @p_status, @p_bank_account_number, @p_account_holder_name, @p_bank_name, @p_ifsc_code, @p_branch_name);";

            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_middleman_id_or_code", middlemanCodeOrId.Trim());
            AddParam(cmd, "@p_full_name", request.FullName.Trim());
            AddParam(cmd, "@p_email", Clean(request.Email));
            AddParam(cmd, "@p_mobile_number", request.MobileNumber.Trim());
            AddParam(cmd, "@p_business_name", request.BusinessName.Trim());
            AddParam(cmd, "@p_gstin", (request.Gstin ?? string.Empty).Trim().ToUpperInvariant());
            AddParam(cmd, "@p_pan", (request.Pan ?? string.Empty).Trim().ToUpperInvariant());
            AddParam(cmd, "@p_market_yard_location", request.MarketYardLocation.Trim());
            AddParam(cmd, "@p_district", request.District.Trim());
            AddParam(cmd, "@p_state", request.State.Trim());
            AddParam(cmd, "@p_pin_code", Clean(request.PinCode));
            AddParam(cmd, "@p_opening_balance", request.OpeningBalance);
            AddParam(cmd, "@p_status", Clean(request.Status));
            AddParam(cmd, "@p_bank_account_number", Clean(request.BankAccountNumber));
            AddParam(cmd, "@p_account_holder_name", Clean(request.AccountHolderName));
            AddParam(cmd, "@p_bank_name", Clean(request.BankName));
            AddParam(cmd, "@p_ifsc_code", Clean(request.IfscCode));
            AddParam(cmd, "@p_branch_name", Clean(request.BranchName));

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            return await ReadMiddlemanDetailFromResultSetsAsync(reader, cancellationToken);
        }

        public async Task<bool> ToggleMiddlemanStatusAsync(long vendorId, string middlemanCodeOrId, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_ToggleMiddlemanStatus(@p_vendor_id, @p_middleman_id_or_code);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_middleman_id_or_code", middlemanCodeOrId.Trim());

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            if (await reader.ReadAsync(cancellationToken))
            {
                return SafeBool(reader["Toggled"]);
            }
            return false;
        }

        public async Task<List<VendorMiddlemanTransactionDto>> GetMiddlemanTransactionsAsync(long vendorId, string middlemanCodeOrId, CancellationToken cancellationToken = default)
        {
            var list = new List<VendorMiddlemanTransactionDto>();
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetMiddlemanTransactions(@p_vendor_id, @p_middleman_id_or_code);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_middleman_id_or_code", middlemanCodeOrId.Trim());

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                list.Add(MapMiddlemanTransaction(reader));
            }
            return list;
        }

        public async Task<List<VendorMiddlemanPaymentDto>> GetMiddlemanPaymentsAsync(long vendorId, string middlemanCodeOrId, CancellationToken cancellationToken = default)
        {
            var list = new List<VendorMiddlemanPaymentDto>();
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetMiddlemanPayments(@p_vendor_id, @p_middleman_id_or_code);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_middleman_id_or_code", middlemanCodeOrId.Trim());

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                list.Add(MapMiddlemanPayment(reader));
            }
            return list;
        }

        public async Task<List<VendorMiddlemanOtpLogDto>> GetMiddlemanOtpLogsAsync(long vendorId, string middlemanCodeOrId, CancellationToken cancellationToken = default)
        {
            var list = new List<VendorMiddlemanOtpLogDto>();
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetMiddlemanOtpLogs(@p_vendor_id, @p_middleman_id_or_code);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_middleman_id_or_code", middlemanCodeOrId.Trim());

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                list.Add(MapMiddlemanOtpLog(reader));
            }
            return list;
        }

        public async Task<byte[]> ExportMiddlemenCsvAsync(long vendorId, CancellationToken cancellationToken = default)
        {
            var middlemen = await GetMiddlemenAsync(vendorId, null, null, null, null, cancellationToken);
            var sb = new StringBuilder();
            sb.AppendLine("Middleman ID,Name,Business Name,GSTIN,Mobile,Location,District,State,Total Transactions,Quantity,Total Amount,Due Amount,Status");

            foreach (var m in middlemen)
            {
                sb.AppendLine($"\"{m.MiddlemanCode}\",\"{m.MiddlemanName}\",\"{m.BusinessName}\",\"{m.Gstin}\",\"{m.MobileNumber}\",\"{m.MarketYardLocation}\",\"{m.District}\",\"{m.State}\",{m.TotalTransactions},{m.TotalTransactionQuantity} {m.QuantityUnit},{m.TotalTransactionAmount},{m.DueAmount},\"{m.Status}\"");
            }

            return Encoding.UTF8.GetBytes(sb.ToString());
        }

        private static async Task<VendorMiddlemanDetailDto?> ReadMiddlemanDetailFromResultSetsAsync(DbDataReader reader, CancellationToken cancellationToken)
        {
            if (!await reader.ReadAsync(cancellationToken))
                return null;

            var detail = new VendorMiddlemanDetailDto
            {
                Id = SafeLong(reader["Id"]),
                MiddlemanCode = SafeString(reader["MiddlemanCode"]),
                FullName = SafeString(reader["FullName"]),
                Email = SafeNullableString(reader["Email"]),
                MobileNumber = SafeString(reader["MobileNumber"]),
                BusinessName = SafeString(reader["BusinessName"]),
                Gstin = SafeString(reader["Gstin"]),
                Pan = SafeString(reader["Pan"]),
                MarketYardLocation = SafeString(reader["MarketYardLocation"]),
                PremisesAddress = SafeOptionalNullableString(reader, "PremisesAddress"),
                VillageArea = SafeOptionalNullableString(reader, "VillageArea"),
                Mandal = SafeOptionalNullableString(reader, "Mandal"),
                District = SafeString(reader["District"]),
                State = SafeString(reader["State"]),
                PinCode = SafeNullableString(reader["PinCode"]),
                Country = SafeOptionalNullableString(reader, "Country"),
                Latitude = SafeOptionalNullableDecimal(reader, "Latitude"),
                Longitude = SafeOptionalNullableDecimal(reader, "Longitude"),
                OpeningBalance = SafeDecimal(reader["OpeningBalance"]),
                BankAccountNumber = SafeNullableString(reader["BankAccountNumber"]),
                AccountHolderName = SafeNullableString(reader["AccountHolderName"]),
                BankName = SafeNullableString(reader["BankName"]),
                IfscCode = SafeNullableString(reader["IfscCode"]),
                BranchName = SafeNullableString(reader["BranchName"]),
                Status = SafeString(reader["Status"]),
                RegisteredAt = SafeDateTime(reader["RegisteredAt"])
            };

            var purchases = new List<VendorMiddlemanTransactionDto>();
            if (await reader.NextResultAsync(cancellationToken))
            {
                while (await reader.ReadAsync(cancellationToken))
                {
                    purchases.Add(MapMiddlemanTransaction(reader));
                }
            }

            var payments = new List<VendorMiddlemanPaymentDto>();
            if (await reader.NextResultAsync(cancellationToken))
            {
                while (await reader.ReadAsync(cancellationToken))
                {
                    payments.Add(MapMiddlemanPayment(reader));
                }
            }

            var otpLogs = new List<VendorMiddlemanOtpLogDto>();
            if (await reader.NextResultAsync(cancellationToken))
            {
                while (await reader.ReadAsync(cancellationToken))
                {
                    otpLogs.Add(MapMiddlemanOtpLog(reader));
                }
            }

            detail.TotalTransactionsCount = purchases.Count;
            detail.TotalTransactionsQuantity = purchases.Sum(p => p.Quantity);
            detail.TotalTransactionAmount = purchases.Sum(p => p.TotalAmount);
            detail.PaymentsSettled = payments.Where(p => string.Equals(p.Status, "Completed", StringComparison.OrdinalIgnoreCase)).Sum(p => p.Amount);
            detail.OutstandingPayables = purchases.Sum(p => p.DueAmount);
            detail.Transactions = purchases;
            detail.Payments = payments;
            detail.OtpLogs = otpLogs;

            return detail;
        }

        private static VendorMiddlemanTransactionDto MapMiddlemanTransaction(DbDataReader reader) => new()
        {
            Id = SafeLong(reader["Id"]),
            PurchaseCode = SafeString(reader["PurchaseCode"]),
            BillNumber = SafeString(reader["BillNumber"]),
            CropName = SafeString(reader["CropName"]),
            CropVariety = SafeString(reader["CropVariety"]),
            Quantity = SafeDecimal(reader["Quantity"]),
            Unit = SafeString(reader["Unit"]),
            RatePerUnit = SafeDecimal(reader["RatePerUnit"]),
            TotalAmount = SafeDecimal(reader["TotalAmount"]),
            DueAmount = SafeDecimal(reader["DueAmount"]),
            PaymentStatus = SafeString(reader["PaymentStatus"]),
            PurchaseDate = SafeDateTime(reader["PurchaseDate"])
        };

        private static VendorMiddlemanPaymentDto MapMiddlemanPayment(DbDataReader reader) => new()
        {
            Id = SafeLong(reader["Id"]),
            PaymentCode = SafeString(reader["PaymentCode"]),
            VoucherNumber = SafeString(reader["VoucherNumber"]),
            Amount = SafeDecimal(reader["Amount"]),
            PaymentMethod = SafeString(reader["PaymentMethod"]),
            PaymentDate = SafeDateTime(reader["PaymentDate"]),
            ReferenceNumber = SafeNullableString(reader["ReferenceNumber"]),
            Status = SafeString(reader["Status"]),
            Notes = SafeNullableString(reader["Notes"])
        };

        private static VendorMiddlemanOtpLogDto MapMiddlemanOtpLog(DbDataReader reader) => new()
        {
            Id = SafeLong(reader["Id"]),
            OtpCode = SafeString(reader["OtpCode"]),
            Purpose = SafeString(reader["Purpose"]),
            ActionDetails = SafeString(reader["ActionDetails"]),
            Status = SafeString(reader["Status"]),
            VerifiedAt = SafeNullableDateTime(reader["VerifiedAt"]),
            CreatedAt = SafeDateTime(reader["CreatedAt"])
        };

        // ==========================================
        // CUSTOMERS DIRECTORY
        // ==========================================

        public async Task<VendorCustomersOverviewDto> GetCustomersOverviewAsync(long vendorId, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetCustomersOverview(@p_vendor_id);";
            AddParam(cmd, "@p_vendor_id", vendorId);

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            if (await reader.ReadAsync(cancellationToken))
            {
                return new VendorCustomersOverviewDto
                {
                    TotalCustomers = SafeInt(reader["TotalCustomers"]),
                    ActiveCustomers = SafeInt(reader["ActiveCustomers"]),
                    InactiveCustomers = SafeInt(reader["InactiveCustomers"]),
                    TotalOrders = SafeInt(reader["TotalOrders"]),
                    TotalSalesAmount = SafeDecimal(reader["TotalSalesAmount"]),
                    TotalReceivablesDue = SafeDecimal(reader["TotalReceivablesDue"])
                };
            }

            return new VendorCustomersOverviewDto();
        }

        public async Task<List<VendorCustomerSummaryDto>> GetCustomersAsync(
            long vendorId, string? search, string? district, string? state, string? status, CancellationToken cancellationToken = default)
        {
            var list = new List<VendorCustomerSummaryDto>();
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetCustomers(@p_vendor_id, @p_search, @p_district, @p_state, @p_status);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_search", Clean(search));
            AddParam(cmd, "@p_district", Clean(district));
            AddParam(cmd, "@p_state", Clean(state));
            AddParam(cmd, "@p_status", Clean(status));

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                list.Add(new VendorCustomerSummaryDto
                {
                    Id = SafeLong(reader["Id"]),
                    CustomerCode = SafeString(reader["CustomerCode"]),
                    CustomerName = SafeString(reader["CustomerName"]),
                    BusinessName = SafeString(reader["BusinessName"]),
                    CustomerType = SafeString(reader["CustomerType"]),
                    MobileNumber = SafeString(reader["MobileNumber"]),
                    Email = SafeNullableString(reader["Email"]),
                    Address = SafeString(reader["Address"]),
                    District = SafeString(reader["District"]),
                    State = SafeString(reader["State"]),
                    TotalOrders = SafeInt(reader["TotalOrders"]),
                    TotalPurchaseQuantity = SafeDecimal(reader["TotalPurchaseQuantity"]),
                    QuantityUnit = SafeString(reader["QuantityUnit"]),
                    TotalSalesAmount = SafeDecimal(reader["TotalSalesAmount"]),
                    ReceivableAmount = SafeDecimal(reader["ReceivableAmount"]),
                    Status = SafeString(reader["Status"])
                });
            }

            return list;
        }

        public async Task<VendorCustomerDetailDto?> GetCustomerByIdAsync(long vendorId, string customerCodeOrId, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_GetCustomerById(@p_vendor_id, @p_customer_id_or_code);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_customer_id_or_code", customerCodeOrId.Trim());

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            return await ReadCustomerDetailFromResultSetsAsync(reader, cancellationToken);
        }

        public async Task<VendorCustomerDetailDto> CreateCustomerAsync(long vendorId, CreateVendorCustomerRequest request, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_CreateCustomer(@p_vendor_id, @p_customer_name, @p_business_name, @p_customer_type, @p_mobile_number, @p_email, @p_address, @p_district, @p_state, @p_pin_code, @p_gstin, @p_credit_limit, @p_pan, @p_opening_balance, @p_bank_account_number, @p_account_holder_name, @p_bank_name, @p_ifsc_code, @p_branch_name);";

            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_customer_name", request.CustomerName.Trim());
            AddParam(cmd, "@p_business_name", request.BusinessName.Trim());
            AddParam(cmd, "@p_customer_type", request.CustomerType.Trim());
            AddParam(cmd, "@p_mobile_number", request.MobileNumber.Trim());
            AddParam(cmd, "@p_email", Clean(request.Email));
            AddParam(cmd, "@p_address", request.Address.Trim());
            AddParam(cmd, "@p_district", request.District.Trim());
            AddParam(cmd, "@p_state", request.State.Trim());
            AddParam(cmd, "@p_pin_code", Clean(request.PinCode));
            AddParam(cmd, "@p_gstin", Clean(request.Gstin)?.ToUpperInvariant());
            AddParam(cmd, "@p_credit_limit", request.CreditLimit);
            AddParam(cmd, "@p_pan", Clean(request.Pan)?.ToUpperInvariant());
            AddParam(cmd, "@p_opening_balance", request.OpeningBalance);
            AddParam(cmd, "@p_bank_account_number", Clean(request.BankAccountNumber));
            AddParam(cmd, "@p_account_holder_name", Clean(request.AccountHolderName));
            AddParam(cmd, "@p_bank_name", Clean(request.BankName));
            AddParam(cmd, "@p_ifsc_code", Clean(request.IfscCode));
            AddParam(cmd, "@p_branch_name", Clean(request.BranchName));

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            return (await ReadCustomerDetailFromResultSetsAsync(reader, cancellationToken))!;
        }

        public async Task<VendorCustomerDetailDto?> UpdateCustomerAsync(long vendorId, string customerCodeOrId, UpdateVendorCustomerRequest request, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_UpdateCustomer(@p_vendor_id, @p_customer_id_or_code, @p_customer_name, @p_business_name, @p_customer_type, @p_mobile_number, @p_email, @p_address, @p_district, @p_state, @p_pin_code, @p_gstin, @p_credit_limit, @p_status, @p_pan, @p_opening_balance, @p_bank_account_number, @p_account_holder_name, @p_bank_name, @p_ifsc_code, @p_branch_name);";

            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_customer_id_or_code", customerCodeOrId.Trim());
            AddParam(cmd, "@p_customer_name", request.CustomerName.Trim());
            AddParam(cmd, "@p_business_name", request.BusinessName.Trim());
            AddParam(cmd, "@p_customer_type", request.CustomerType.Trim());
            AddParam(cmd, "@p_mobile_number", request.MobileNumber.Trim());
            AddParam(cmd, "@p_email", Clean(request.Email));
            AddParam(cmd, "@p_address", request.Address.Trim());
            AddParam(cmd, "@p_district", request.District.Trim());
            AddParam(cmd, "@p_state", request.State.Trim());
            AddParam(cmd, "@p_pin_code", Clean(request.PinCode));
            AddParam(cmd, "@p_gstin", Clean(request.Gstin)?.ToUpperInvariant());
            AddParam(cmd, "@p_credit_limit", request.CreditLimit);
            AddParam(cmd, "@p_status", Clean(request.Status));
            AddParam(cmd, "@p_pan", Clean(request.Pan)?.ToUpperInvariant());
            AddParam(cmd, "@p_opening_balance", request.OpeningBalance);
            AddParam(cmd, "@p_bank_account_number", Clean(request.BankAccountNumber));
            AddParam(cmd, "@p_account_holder_name", Clean(request.AccountHolderName));
            AddParam(cmd, "@p_bank_name", Clean(request.BankName));
            AddParam(cmd, "@p_ifsc_code", Clean(request.IfscCode));
            AddParam(cmd, "@p_branch_name", Clean(request.BranchName));

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            return await ReadCustomerDetailFromResultSetsAsync(reader, cancellationToken);
        }

        public async Task<bool> ToggleCustomerStatusAsync(long vendorId, string customerCodeOrId, CancellationToken cancellationToken = default)
        {
            var conn = await GetOpenConnectionAsync(cancellationToken);
            await using var cmd = conn.CreateCommand();
            cmd.CommandText = "CALL sp_VendorPartners_ToggleCustomerStatus(@p_vendor_id, @p_customer_id_or_code);";
            AddParam(cmd, "@p_vendor_id", vendorId);
            AddParam(cmd, "@p_customer_id_or_code", customerCodeOrId.Trim());

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            if (await reader.ReadAsync(cancellationToken))
            {
                return SafeBool(reader["Toggled"]);
            }
            return false;
        }

        public async Task<byte[]> ExportCustomersCsvAsync(long vendorId, CancellationToken cancellationToken = default)
        {
            var customers = await GetCustomersAsync(vendorId, null, null, null, null, cancellationToken);
            var sb = new StringBuilder();
            sb.AppendLine("Customer ID,Customer Name,Business Name,Type,Mobile,Address,District,State,Total Orders,Total Quantity,Total Sales Amount,Receivables Due,Status");

            foreach (var c in customers)
            {
                sb.AppendLine($"\"{c.CustomerCode}\",\"{c.CustomerName}\",\"{c.BusinessName}\",\"{c.CustomerType}\",\"{c.MobileNumber}\",\"{c.Address}\",\"{c.District}\",\"{c.State}\",{c.TotalOrders},{c.TotalPurchaseQuantity} {c.QuantityUnit},{c.TotalSalesAmount},{c.ReceivableAmount},\"{c.Status}\"");
            }

            return Encoding.UTF8.GetBytes(sb.ToString());
        }

        private static async Task<VendorCustomerDetailDto?> ReadCustomerDetailFromResultSetsAsync(DbDataReader reader, CancellationToken cancellationToken)
        {
            if (!await reader.ReadAsync(cancellationToken))
                return null;

            var detail = new VendorCustomerDetailDto
            {
                Id = SafeLong(reader["Id"]),
                CustomerCode = SafeString(reader["CustomerCode"]),
                CustomerName = SafeString(reader["CustomerName"]),
                BusinessName = SafeString(reader["BusinessName"]),
                CustomerType = SafeString(reader["CustomerType"]),
                MobileNumber = SafeString(reader["MobileNumber"]),
                Email = SafeNullableString(reader["Email"]),
                Address = SafeString(reader["Address"]),
                District = SafeString(reader["District"]),
                State = SafeString(reader["State"]),
                PinCode = SafeNullableString(reader["PinCode"]),
                Gstin = SafeNullableString(reader["Gstin"]),
                Pan = SafeNullableString(reader["Pan"]),
                CreditLimit = SafeDecimal(reader["CreditLimit"]),
                OpeningBalance = SafeDecimal(reader["OpeningBalance"]),
                BankAccountNumber = SafeNullableString(reader["BankAccountNumber"]),
                AccountHolderName = SafeNullableString(reader["AccountHolderName"]),
                BankName = SafeNullableString(reader["BankName"]),
                IfscCode = SafeNullableString(reader["IfscCode"]),
                BranchName = SafeNullableString(reader["BranchName"]),
                Status = SafeString(reader["Status"])
            };

            var orders = new List<VendorCustomerOrderDto>();
            if (await reader.NextResultAsync(cancellationToken))
            {
                while (await reader.ReadAsync(cancellationToken))
                {
                    orders.Add(new VendorCustomerOrderDto
                    {
                        Id = SafeLong(reader["Id"]),
                        OrderCode = SafeString(reader["OrderCode"]),
                        ProductName = SafeString(reader["ProductName"]),
                        Quantity = SafeDecimal(reader["Quantity"]),
                        Unit = SafeString(reader["Unit"]),
                        TotalAmount = SafeDecimal(reader["TotalAmount"]),
                        DueAmount = SafeDecimal(reader["DueAmount"]),
                        OrderStatus = SafeString(reader["OrderStatus"]),
                        OrderDate = SafeDateTime(reader["OrderDate"])
                    });
                }
            }

            detail.TotalOrders = orders.Count;
            detail.TotalPurchaseQuantity = orders.Sum(o => o.Quantity);
            detail.QuantityUnit = orders.FirstOrDefault()?.Unit ?? "Quintal";
            detail.TotalSalesAmount = orders.Sum(o => o.TotalAmount);
            detail.ReceivableAmount = orders.Sum(o => o.DueAmount);
            detail.Orders = orders;

            return detail;
        }

        private static string NormalizeLast10Digits(string? mobile)
        {
            if (string.IsNullOrWhiteSpace(mobile)) return string.Empty;
            var digits = new string(mobile.Where(char.IsDigit).ToArray());
            return digits.Length > 10 ? digits[^10..] : digits;
        }

        private static string NormalizeCropKey(string? cropName)
        {
            if (string.IsNullOrWhiteSpace(cropName)) return string.Empty;
            var sb = new StringBuilder(cropName.Length);
            foreach (var ch in cropName.Trim().ToLowerInvariant())
            {
                if (char.IsLetterOrDigit(ch)) sb.Append(ch);
            }
            var key = sb.ToString();
            if (key is "termeric" or "tumeric" or "turmaric" or "haldi") return "turmeric";
            if (key is "chilly" or "chilli" or "chillies" or "redchilli" or "redchilly" or "mirchi") return "chilli";
            if (key is "groundnuts" or "peanut" or "peanuts") return "groundnut";
            return key;
        }

        private static decimal UnitToKgFactor(string? unit)
        {
            var u = (unit ?? string.Empty).Trim().ToLowerInvariant();
            if (u.StartsWith("ton") || u is "mt" or "metric ton" or "t") return 1000m;
            if (u.StartsWith("quin") || u.StartsWith("qtl")) return 100m;
            if (u.StartsWith("bag")) return 50m;
            return 1m;
        }

        private static string CanonicalUnitName(string? unit)
        {
            var u = (unit ?? string.Empty).Trim().ToLowerInvariant();
            if (u.StartsWith("ton") || u is "mt" or "metric ton" or "t") return "Ton";
            if (u.StartsWith("quin") || u.StartsWith("qtl")) return "Quintal";
            if (u.StartsWith("bag")) return "Bags";
            if (u.StartsWith("kg") || u.StartsWith("kilo")) return "Kg";
            return string.IsNullOrWhiteSpace(unit) ? "Quintal" : unit.Trim();
        }

        private async Task EnrichFarmersRegisteredCropsAsync(DbConnection conn, List<VendorFarmerSummaryDto> farmers, CancellationToken cancellationToken)
        {
            if (farmers.Count == 0) return;

            var cropsByCode = new Dictionary<string, List<VendorFarmerCropDto>>(StringComparer.OrdinalIgnoreCase);
            var cropsByMobile = new Dictionary<string, List<VendorFarmerCropDto>>(StringComparer.OrdinalIgnoreCase);

            await using var cmd = conn.CreateCommand();
            cmd.CommandText = @"
                SELECT fc.`id`, fc.`crop_name`, fc.`crop_variety`, fc.`quality_grade`, fc.`unit`, fc.`expected_selling_price`,
                       COALESCE(NULLIF(TRIM(f.`FarmerCode`), ''), CONCAT('FAR-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) AS `FarmerCode`,
                       COALESCE(NULLIF(TRIM(u.`Mobile`), ''), COALESCE(f.`Mobile`, '')) AS `Mobile`
                FROM `farmer_crops` fc
                INNER JOIN `Farmers` f ON f.`Id` = fc.`farmer_id`
                INNER JOIN `Users` u ON u.`Id` = f.`UserId` AND u.`Role` = 'Farmer'
                WHERE fc.`is_active` = 1 AND NULLIF(TRIM(fc.`crop_name`), '') IS NOT NULL
                ORDER BY fc.`crop_name` ASC, fc.`id` DESC;";

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                var dto = new VendorFarmerCropDto
                {
                    CropId = SafeLong(reader["id"]),
                    CropName = SafeString(reader["crop_name"]).Trim(),
                    CropVariety = SafeNullableString(reader["crop_variety"]),
                    QualityGrade = SafeNullableString(reader["quality_grade"]),
                    Unit = CanonicalUnitName(SafeString(reader["unit"])),
                    ExpectedPrice = SafeDecimal(reader["expected_selling_price"])
                };

                var code = SafeString(reader["FarmerCode"]).Trim();
                var mob = NormalizeLast10Digits(SafeString(reader["Mobile"]));

                if (!string.IsNullOrEmpty(code))
                {
                    if (!cropsByCode.TryGetValue(code, out var listByCode))
                    {
                        listByCode = new List<VendorFarmerCropDto>();
                        cropsByCode[code] = listByCode;
                    }
                    listByCode.Add(dto);
                }

                if (!string.IsNullOrEmpty(mob))
                {
                    if (!cropsByMobile.TryGetValue(mob, out var listByMob))
                    {
                        listByMob = new List<VendorFarmerCropDto>();
                        cropsByMobile[mob] = listByMob;
                    }
                    listByMob.Add(dto);
                }
            }

            foreach (var farmer in farmers)
            {
                List<VendorFarmerCropDto>? matched = null;
                if (!string.IsNullOrWhiteSpace(farmer.FarmerCode) && cropsByCode.TryGetValue(farmer.FarmerCode.Trim(), out var byCode))
                {
                    matched = byCode;
                }
                else
                {
                    var mob = NormalizeLast10Digits(farmer.MobileNumber);
                    if (!string.IsNullOrEmpty(mob) && cropsByMobile.TryGetValue(mob, out var byMob))
                    {
                        matched = byMob;
                    }
                }

                if (matched != null && matched.Count > 0)
                {
                    farmer.RegisteredCropDetails = matched;
                    farmer.RegisteredCrops = string.Join(", ", matched.Select(c => c.CropName).Distinct(StringComparer.OrdinalIgnoreCase));
                }
            }
        }

        private async Task EnrichFarmerDetailRegisteredCropsAsync(DbConnection conn, VendorFarmerDetailDto detail, CancellationToken cancellationToken)
        {
            var tmp = new List<VendorFarmerSummaryDto>
            {
                new()
                {
                    Id = detail.Id,
                    FarmerCode = detail.FarmerCode,
                    MobileNumber = detail.MobileNumber,
                    RegisteredCrops = detail.RegisteredCrops
                }
            };
            await EnrichFarmersRegisteredCropsAsync(conn, tmp, cancellationToken);
            detail.RegisteredCropDetails = tmp[0].RegisteredCropDetails;
            if (!string.IsNullOrWhiteSpace(tmp[0].RegisteredCrops))
            {
                detail.RegisteredCrops = tmp[0].RegisteredCrops;
            }
        }

        private async Task<Dictionary<long, List<VendorMiddlemanAvailableProductDto>>> LoadMiddlemanInventoryByUserIdsAsync(
            DbConnection conn, IEnumerable<long> middlemanUserIds, bool syncBeforeRead, CancellationToken cancellationToken)
        {
            var ids = middlemanUserIds.Where(id => id > 0).Distinct().ToList();
            var result = new Dictionary<long, List<VendorMiddlemanAvailableProductDto>>();
            if (ids.Count == 0) return result;

            if (syncBeforeRead)
            {
                foreach (var mmUserId in ids)
                {
                    try
                    {
                        await using var syncCmd = conn.CreateCommand();
                        syncCmd.CommandText = "CALL sp_MiddlemanSyncConfirmedPurchasesToInventory(@p_mid);";
                        AddParam(syncCmd, "@p_mid", mmUserId);
                        await syncCmd.ExecuteNonQueryAsync(cancellationToken);
                    }
                    catch
                    {
                        // Non-fatal: continue reading existing inventory rows
                    }
                }
            }

            var rawRows = new List<(long MiddlemanId, long Id, string CropName, string CropVariety, decimal AvailableQty, string Unit, decimal AvgRate, string QualityGrade)>();
            await using (var cmd = conn.CreateCommand())
            {
                var paramNames = new List<string>(ids.Count);
                for (int i = 0; i < ids.Count; i++)
                {
                    var pName = $"@m{i}";
                    paramNames.Add(pName);
                    AddParam(cmd, pName, ids[i]);
                }

                cmd.CommandText = $@"
                    SELECT `id`, `middleman_id`, `crop_name`, `crop_variety`, `available_quantity`, `unit`,
                           CASE WHEN `average_cost` > 0 THEN `average_cost` ELSE `purchase_rate` END AS `rate`,
                           COALESCE(NULLIF(TRIM(`quality_grade`), ''), 'Grade A') AS `quality_grade`
                    FROM `middleman_inventory`
                    WHERE `middleman_id` IN ({string.Join(",", paramNames)})
                      AND `available_quantity` > 0
                      AND NULLIF(TRIM(`crop_name`), '') IS NOT NULL
                    ORDER BY `crop_name` ASC, `id` ASC;";

                await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
                while (await reader.ReadAsync(cancellationToken))
                {
                    rawRows.Add((
                        SafeLong(reader["middleman_id"]),
                        SafeLong(reader["id"]),
                        SafeString(reader["crop_name"]).Trim(),
                        string.IsNullOrWhiteSpace(SafeNullableString(reader["crop_variety"])) ? "Standard" : SafeString(reader["crop_variety"]).Trim(),
                        SafeDecimal(reader["available_quantity"]),
                        CanonicalUnitName(SafeString(reader["unit"])),
                        SafeDecimal(reader["rate"]),
                        SafeString(reader["quality_grade"]).Trim()
                    ));
                }
            }

            foreach (var byUser in rawRows.GroupBy(r => r.MiddlemanId))
            {
                var aggregated = new List<VendorMiddlemanAvailableProductDto>();
                foreach (var cropGroup in byUser.GroupBy(r => NormalizeCropKey(r.CropName)))
                {
                    var rows = cropGroup.ToList();
                    var primaryRow = rows.OrderByDescending(r => r.AvailableQty * UnitToKgFactor(r.Unit)).First();
                    var targetUnit = primaryRow.Unit;
                    var targetFactor = UnitToKgFactor(targetUnit);

                    decimal totalKg = 0m;
                    decimal weightedRateSum = 0m;
                    foreach (var r in rows)
                    {
                        var rowKg = r.AvailableQty * UnitToKgFactor(r.Unit);
                        totalKg += rowKg;
                        var ratePerTargetUnit = r.AvgRate * (targetFactor / UnitToKgFactor(r.Unit));
                        weightedRateSum += ratePerTargetUnit * rowKg;
                    }

                    var totalQtyInTargetUnit = Math.Round(totalKg / targetFactor, 2, MidpointRounding.AwayFromZero);
                    if (totalQtyInTargetUnit <= 0m) continue;

                    var avgRate = totalKg > 0m ? Math.Round(weightedRateSum / totalKg, 2, MidpointRounding.AwayFromZero) : primaryRow.AvgRate;
                    aggregated.Add(new VendorMiddlemanAvailableProductDto
                    {
                        InventoryId = primaryRow.Id,
                        CropName = primaryRow.CropName,
                        CropVariety = primaryRow.CropVariety,
                        AvailableQuantity = totalQtyInTargetUnit,
                        Unit = targetUnit,
                        AverageRate = avgRate,
                        QualityGrade = primaryRow.QualityGrade,
                        Status = totalQtyInTargetUnit <= 10m ? "Low Stock" : "In Stock"
                    });
                }

                result[byUser.Key] = aggregated.OrderBy(p => p.CropName, StringComparer.OrdinalIgnoreCase).ToList();
            }

            return result;
        }

        private async Task<Dictionary<long, long>> ResolveMiddlemanPortalUserIdsAsync(
            DbConnection conn, long vendorId, List<(long Id, string Code, string Mobile)> middlemen, CancellationToken cancellationToken)
        {
            var resolved = new Dictionary<long, long>();
            if (middlemen.Count == 0) return resolved;

            var byLink = new Dictionary<long, long>();
            var byCode = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            var byMobile = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
            var activePortalUserIds = new HashSet<long>();

            await using (var cmd = conn.CreateCommand())
            {
                cmd.CommandText = @"
                    SELECT vml.`VendorMiddlemanId`, vml.`MiddlemanId`
                    FROM `vendor_middleman_links` vml
                    INNER JOIN `vendor_middlemen` vm ON vm.`Id` = vml.`VendorMiddlemanId`
                    WHERE vm.`VendorId` = @p_vid;";
                AddParam(cmd, "@p_vid", vendorId);
                await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
                while (await reader.ReadAsync(cancellationToken))
                {
                    byLink[SafeLong(reader["VendorMiddlemanId"])] = SafeLong(reader["MiddlemanId"]);
                }
            }

            await using (var cmd = conn.CreateCommand())
            {
                cmd.CommandText = @"
                    SELECT u.`Id`,
                           COALESCE(NULLIF(TRIM(mp.`MiddlemanPortalId`), ''), CONCAT('MID-', YEAR(u.`CreatedAt`), '-', LPAD(u.`Id`, 4, '0'))) AS `PortalCode`,
                           COALESCE(NULLIF(TRIM(u.`Mobile`), ''), COALESCE(mp.`Mobile`, '')) AS `Mobile`
                    FROM `Users` u
                    LEFT JOIN `MiddlemanProfiles` mp ON mp.`UserId` = u.`Id`
                    WHERE u.`Role` IN ('Middleman', '2') AND u.`IsActive` = 1;";
                await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
                while (await reader.ReadAsync(cancellationToken))
                {
                    var uid = SafeLong(reader["Id"]);
                    activePortalUserIds.Add(uid);
                    var code = SafeString(reader["PortalCode"]).Trim();
                    var mob = NormalizeLast10Digits(SafeString(reader["Mobile"]));
                    if (!string.IsNullOrEmpty(code) && !byCode.ContainsKey(code)) byCode[code] = uid;
                    if (!string.IsNullOrEmpty(mob) && !byMobile.ContainsKey(mob)) byMobile[mob] = uid;
                }
            }

            foreach (var m in middlemen)
            {
                if (byLink.TryGetValue(m.Id, out var linkedUid) && linkedUid > 0)
                {
                    resolved[m.Id] = linkedUid;
                }
                else if (!string.IsNullOrWhiteSpace(m.Code) && byCode.TryGetValue(m.Code.Trim(), out var codeUid))
                {
                    resolved[m.Id] = codeUid;
                }
                else
                {
                    var mob = NormalizeLast10Digits(m.Mobile);
                    if (!string.IsNullOrEmpty(mob) && byMobile.TryGetValue(mob, out var mobUid))
                    {
                        resolved[m.Id] = mobUid;
                    }
                    else if (activePortalUserIds.Contains(m.Id))
                    {
                        resolved[m.Id] = m.Id;
                    }
                }
            }

            return resolved;
        }

        private sealed record MiddlemanLocationSnapshot(
            string? PremisesAddress,
            string? VillageArea,
            string? Mandal,
            string? District,
            string? State,
            string? PinCode,
            string? Country,
            decimal? Latitude,
            decimal? Longitude);

        private async Task<Dictionary<long, MiddlemanLocationSnapshot>> LoadMiddlemanLocationsByUserIdsAsync(
            DbConnection conn, IEnumerable<long> middlemanUserIds, CancellationToken cancellationToken)
        {
            var result = new Dictionary<long, MiddlemanLocationSnapshot>();
            var ids = middlemanUserIds.Where(id => id > 0).Distinct().ToList();
            if (ids.Count == 0) return result;

            await using var cmd = conn.CreateCommand();
            var paramNames = new List<string>(ids.Count);
            for (int i = 0; i < ids.Count; i++)
            {
                var pName = $"@p_loc_uid_{i}";
                paramNames.Add(pName);
                AddParam(cmd, pName, ids[i]);
            }

            cmd.CommandText = $@"
                SELECT `UserId`, `PremisesAddress`, `VillageArea`, `Mandal`,
                       `District`, `State`, `PinCode`, `Country`, `Latitude`, `Longitude`
                FROM `MiddlemanProfiles`
                WHERE `UserId` IN ({string.Join(",", paramNames)});";

            await using var reader = await cmd.ExecuteReaderAsync(cancellationToken);
            while (await reader.ReadAsync(cancellationToken))
            {
                var uid = SafeLong(reader["UserId"]);
                result[uid] = new MiddlemanLocationSnapshot(
                    SafeNullableString(reader["PremisesAddress"]),
                    SafeNullableString(reader["VillageArea"]),
                    SafeNullableString(reader["Mandal"]),
                    SafeNullableString(reader["District"]),
                    SafeNullableString(reader["State"]),
                    SafeNullableString(reader["PinCode"]),
                    SafeNullableString(reader["Country"]),
                    SafeOptionalNullableDecimal(reader, "Latitude"),
                    SafeOptionalNullableDecimal(reader, "Longitude"));
            }

            return result;
        }

        private async Task EnrichMiddlemenInventoryAsync(DbConnection conn, long vendorId, List<VendorMiddlemanSummaryDto> middlemen, CancellationToken cancellationToken)
        {
            if (middlemen.Count == 0) return;

            var idMap = await ResolveMiddlemanPortalUserIdsAsync(
                conn,
                vendorId,
                middlemen.Select(m => (m.Id, m.MiddlemanCode, m.MobileNumber)).ToList(),
                cancellationToken);

            var invByUser = await LoadMiddlemanInventoryByUserIdsAsync(conn, idMap.Values, syncBeforeRead: false, cancellationToken);
            var locByUser = await LoadMiddlemanLocationsByUserIdsAsync(conn, idMap.Values, cancellationToken);

            foreach (var m in middlemen)
            {
                if (idMap.TryGetValue(m.Id, out var portalUid))
                {
                    m.MiddlemanPortalUserId = portalUid;
                    if (invByUser.TryGetValue(portalUid, out var products))
                    {
                        m.AvailableProducts = products;
                    }
                    if (locByUser.TryGetValue(portalUid, out var loc))
                    {
                        if (!string.IsNullOrWhiteSpace(loc.PremisesAddress))
                        {
                            m.PremisesAddress = loc.PremisesAddress;
                            m.MarketYardLocation = loc.PremisesAddress;
                        }
                        else if (!string.IsNullOrWhiteSpace(loc.VillageArea))
                        {
                            m.MarketYardLocation = loc.VillageArea;
                        }
                        if (!string.IsNullOrWhiteSpace(loc.VillageArea)) m.VillageArea = loc.VillageArea;
                        if (!string.IsNullOrWhiteSpace(loc.Mandal)) m.Mandal = loc.Mandal;
                        if (!string.IsNullOrWhiteSpace(loc.District)) m.District = loc.District;
                        if (!string.IsNullOrWhiteSpace(loc.State)) m.State = loc.State;
                        if (!string.IsNullOrWhiteSpace(loc.PinCode)) m.PinCode = loc.PinCode;
                        if (!string.IsNullOrWhiteSpace(loc.Country)) m.Country = loc.Country;
                        if (loc.Latitude.HasValue && loc.Longitude.HasValue)
                        {
                            m.Latitude = loc.Latitude;
                            m.Longitude = loc.Longitude;
                        }
                    }
                }
            }
        }

        private async Task EnrichMiddlemanDetailInventoryAsync(DbConnection conn, long vendorId, VendorMiddlemanDetailDto detail, CancellationToken cancellationToken)
        {
            var idMap = await ResolveMiddlemanPortalUserIdsAsync(
                conn,
                vendorId,
                new List<(long, string, string)> { (detail.Id, detail.MiddlemanCode, detail.MobileNumber) },
                cancellationToken);

            if (idMap.TryGetValue(detail.Id, out var portalUid))
            {
                detail.MiddlemanPortalUserId = portalUid;
                var invByUser = await LoadMiddlemanInventoryByUserIdsAsync(conn, new[] { portalUid }, syncBeforeRead: true, cancellationToken);
                if (invByUser.TryGetValue(portalUid, out var products))
                {
                    detail.AvailableProducts = products;
                }
                var locByUser = await LoadMiddlemanLocationsByUserIdsAsync(conn, new[] { portalUid }, cancellationToken);
                if (locByUser.TryGetValue(portalUid, out var loc))
                {
                    if (!string.IsNullOrWhiteSpace(loc.PremisesAddress))
                    {
                        detail.PremisesAddress = loc.PremisesAddress;
                        detail.MarketYardLocation = loc.PremisesAddress;
                    }
                    else if (!string.IsNullOrWhiteSpace(loc.VillageArea))
                    {
                        detail.MarketYardLocation = loc.VillageArea;
                    }
                    if (!string.IsNullOrWhiteSpace(loc.VillageArea)) detail.VillageArea = loc.VillageArea;
                    if (!string.IsNullOrWhiteSpace(loc.Mandal)) detail.Mandal = loc.Mandal;
                    if (!string.IsNullOrWhiteSpace(loc.District)) detail.District = loc.District;
                    if (!string.IsNullOrWhiteSpace(loc.State)) detail.State = loc.State;
                    if (!string.IsNullOrWhiteSpace(loc.PinCode)) detail.PinCode = loc.PinCode;
                    if (!string.IsNullOrWhiteSpace(loc.Country)) detail.Country = loc.Country;
                    if (loc.Latitude.HasValue && loc.Longitude.HasValue)
                    {
                        detail.Latitude = loc.Latitude;
                        detail.Longitude = loc.Longitude;
                    }
                }
            }
        }

        private static bool HasColumn(DbDataReader reader, string columnName)
        {
            for (int i = 0; i < reader.FieldCount; i++)
            {
                if (string.Equals(reader.GetName(i), columnName, StringComparison.OrdinalIgnoreCase))
                    return true;
            }
            return false;
        }

        private static string? SafeOptionalNullableString(DbDataReader reader, string columnName) =>
            HasColumn(reader, columnName) ? SafeNullableString(reader[columnName]) : null;

        private static decimal? SafeOptionalNullableDecimal(DbDataReader reader, string columnName)
        {
            if (!HasColumn(reader, columnName)) return null;
            var val = reader[columnName];
            return val == null || val is DBNull ? null : Convert.ToDecimal(val, CultureInfo.InvariantCulture);
        }

        private static string? Clean(string? value) => string.IsNullOrWhiteSpace(value) ? null : value.Trim();

        private static void AddParam(DbCommand cmd, string name, object? value)
        {
            var p = cmd.CreateParameter();
            p.ParameterName = name;
            p.Value = value ?? DBNull.Value;
            cmd.Parameters.Add(p);
        }

        private static string SafeString(object? val) => val == null || val is DBNull ? string.Empty : val.ToString() ?? string.Empty;
        private static string? SafeNullableString(object? val) => val == null || val is DBNull ? null : val.ToString();
        private static decimal SafeDecimal(object? val) => val == null || val is DBNull ? 0m : Convert.ToDecimal(val, CultureInfo.InvariantCulture);
        private static int SafeInt(object? val) => val == null || val is DBNull ? 0 : Convert.ToInt32(val, CultureInfo.InvariantCulture);
        private static long SafeLong(object? val) => val == null || val is DBNull ? 0L : Convert.ToInt64(val, CultureInfo.InvariantCulture);
        private static DateTime SafeDateTime(object? val) => val == null || val is DBNull ? DateTime.MinValue : Convert.ToDateTime(val, CultureInfo.InvariantCulture);
        private static DateTime? SafeNullableDateTime(object? val) => val == null || val is DBNull ? null : Convert.ToDateTime(val, CultureInfo.InvariantCulture);
        private static bool SafeBool(object? val) => val != null && !(val is DBNull) && (val is bool b ? b : Convert.ToInt32(val, CultureInfo.InvariantCulture) != 0);
    }
}
