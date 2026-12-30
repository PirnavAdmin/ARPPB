using System.Data;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using MySqlConnector;

namespace AgriPurchaseBilling.Infrastructure.Repositories
{
    public sealed class PosRepository : IPosRepository
    {
        private readonly AppDbContext _db;

        public PosRepository(AppDbContext db)
        {
            _db = db;
        }

        private string ConnStr => _db.Database.GetConnectionString()
            ?? throw new InvalidOperationException("500|Database connection string is not configured.");

        public async Task<PosSessionDto?> GetAuthorizedSessionAsync(long userId, CancellationToken ct = default)
        {
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);

            string cashierName = string.Empty;
            await using (var userCmd = new MySqlCommand("SELECT `FullName` FROM `Users` WHERE `Id` = @uid AND `IsActive` = 1 LIMIT 1;", conn))
            {
                userCmd.Parameters.AddWithValue("@uid", userId);
                var val = await userCmd.ExecuteScalarAsync(ct);
                if (val == null || val == DBNull.Value) return null;
                cashierName = val.ToString()!;
            }

            PosSessionDto? session = null;
            await using (var cmd = new MySqlCommand("CALL sp_pos_session_get(@uid);", conn))
            {
                cmd.Parameters.AddWithValue("@uid", userId);
                await using var r = await cmd.ExecuteReaderAsync(ct);
                if (await r.ReadAsync(ct))
                {
                    session = new PosSessionDto
                    {
                        Authorized = true,
                        UserId = userId,
                        CashierName = cashierName,
                        VendorId = Convert.ToInt64(r["vendor_id"]),
                        StoreId = r["store_id"] == DBNull.Value ? null : Convert.ToInt64(r["store_id"]),
                        PosRole = r["pos_role"]?.ToString() ?? "Cashier",
                        BusinessName = r["business_name"]?.ToString() ?? string.Empty,
                        Gstin = r["gstin"] == DBNull.Value ? null : r["gstin"]?.ToString(),
                        BusinessAddress = r["business_address"] == DBNull.Value ? null : r["business_address"]?.ToString(),
                        Phone = r["phone"] == DBNull.Value ? null : r["phone"]?.ToString()
                    };
                }
            }

            if (session == null) return null;
            if (session.VendorId <= 0)
            {
                session.OwnerType = "Customer";
                return session;
            }
            session.OwnerType = "Vendor";

            await using (var bankCmd = new MySqlCommand(
                "SELECT b.`account_holder_name`, b.`bank_name`, b.`account_number`, b.`ifsc_code` " +
                "FROM `vendor_profiles` vp LEFT JOIN `vendor_bank_accounts` b ON b.`vendor_profile_id` = vp.`id` " +
                "WHERE vp.`vendor_id` = @vid ORDER BY b.`is_primary` DESC, b.`id` ASC LIMIT 1;", conn))
            {
                bankCmd.Parameters.AddWithValue("@vid", session.VendorId);
                await using var r = await bankCmd.ExecuteReaderAsync(ct);
                if (await r.ReadAsync(ct))
                {
                    session.AccountHolderName = r["account_holder_name"] == DBNull.Value ? null : r["account_holder_name"]?.ToString();
                    session.BankName = r["bank_name"] == DBNull.Value ? null : r["bank_name"]?.ToString();
                    session.AccountNumber = r["account_number"] == DBNull.Value ? null : r["account_number"]?.ToString();
                    session.IfscCode = r["ifsc_code"] == DBNull.Value ? null : r["ifsc_code"]?.ToString();
                }
            }

            return session;
        }

        public async Task<PosCreateStoreResultDto> CreateIndependentStoreAsync(long userId, PosCreateStoreRequestDto request, CancellationToken ct = default)
        {
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            var storeCode = $"STR-{userId}-{DateTime.UtcNow:yyyyMMddHHmmss}";
            await using var cmd = new MySqlCommand(
                "CALL sp_pos_independent_store_create(@uid, @code, @sname, @bname, @oname, @btype, @mob, @email, @gst, @reg, @addr, @city, @dist, @state, @pin, @country, @prefix, @rsize, @tmode, @upi);",
                conn);
            cmd.Parameters.AddWithValue("@uid", userId);
            cmd.Parameters.AddWithValue("@code", storeCode);
            cmd.Parameters.AddWithValue("@sname", request.StoreName.Trim());
            cmd.Parameters.AddWithValue("@bname", (object?)request.BusinessName?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@oname", request.OwnerName.Trim());
            cmd.Parameters.AddWithValue("@btype", string.IsNullOrWhiteSpace(request.BusinessType) ? "Retail Store" : request.BusinessType.Trim());
            cmd.Parameters.AddWithValue("@mob", request.Mobile.Trim());
            cmd.Parameters.AddWithValue("@email", (object?)request.Email?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@gst", (object?)request.Gstin?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@reg", (object?)request.BusinessRegNo?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@addr", (object?)request.Address?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@city", request.City.Trim());
            cmd.Parameters.AddWithValue("@dist", (object?)request.District?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@state", request.State.Trim());
            cmd.Parameters.AddWithValue("@pin", request.Pincode.Trim());
            cmd.Parameters.AddWithValue("@country", string.IsNullOrWhiteSpace(request.Country) ? "India" : request.Country.Trim());
            cmd.Parameters.AddWithValue("@prefix", string.IsNullOrWhiteSpace(request.InvoicePrefix) ? "POS" : request.InvoicePrefix.Trim());
            cmd.Parameters.AddWithValue("@rsize", string.IsNullOrWhiteSpace(request.ReceiptSize) ? "80mm" : request.ReceiptSize.Trim());
            cmd.Parameters.AddWithValue("@tmode", string.IsNullOrWhiteSpace(request.TaxMode) ? "Inclusive" : request.TaxMode.Trim());
            cmd.Parameters.AddWithValue("@upi", (object?)request.UpiId?.Trim() ?? DBNull.Value);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (await r.ReadAsync(ct))
            {
                return new PosCreateStoreResultDto
                {
                    StoreId = Convert.ToInt64(r["store_id"]),
                    StoreCode = r["store_code"]?.ToString() ?? storeCode,
                    StoreName = r["store_name"]?.ToString() ?? request.StoreName.Trim()
                };
            }
            throw new InvalidOperationException("500|Failed to create POS store.");
        }

        public async Task<List<PosStoreDto>> GetStoresAsync(long vendorId, CancellationToken ct = default)
        {
            var list = new List<PosStoreDto>();
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand("CALL sp_pos_stores_get(@vid);", conn);
            cmd.Parameters.AddWithValue("@vid", vendorId);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            while (await r.ReadAsync(ct))
            {
                list.Add(new PosStoreDto
                {
                    Id = Convert.ToInt64(r["id"]),
                    VendorId = Convert.ToInt64(r["vendor_id"]),
                    StoreCode = r["store_code"]?.ToString() ?? string.Empty,
                    StoreName = r["store_name"]?.ToString() ?? string.Empty,
                    Address = r["address"] == DBNull.Value ? null : r["address"]?.ToString(),
                    Phone = r["phone"] == DBNull.Value ? null : r["phone"]?.ToString(),
                    Gstin = r["gstin"] == DBNull.Value ? null : r["gstin"]?.ToString(),
                    IsDefault = Convert.ToInt32(r["is_default"]) == 1
                });
            }
            return list;
        }

        public async Task<List<PosCategoryDto>> GetCategoriesAsync(long vendorId, CancellationToken ct = default)
        {
            var list = new List<PosCategoryDto>();
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand("CALL sp_pos_categories_get(@vid);", conn);
            cmd.Parameters.AddWithValue("@vid", vendorId);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            while (await r.ReadAsync(ct))
            {
                list.Add(new PosCategoryDto
                {
                    Category = r["category"]?.ToString() ?? string.Empty,
                    ProductCount = Convert.ToInt32(r["product_count"])
                });
            }
            return list;
        }

        public async Task<PosPagedResultDto<PosProductDto>> GetProductsAsync(long vendorId, string? search, string? category, int page, int pageSize, CancellationToken ct = default)
        {
            var items = new List<PosProductDto>();
            int total = 0;
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand("CALL sp_pos_products_get(@vid, @q, @cat, @page, @size);", conn);
            cmd.Parameters.AddWithValue("@vid", vendorId);
            cmd.Parameters.AddWithValue("@q", (object?)search?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@cat", (object?)category?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@page", page);
            cmd.Parameters.AddWithValue("@size", pageSize);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (await r.ReadAsync(ct)) total = Convert.ToInt32(r["total_count"]);
            if (await r.NextResultAsync(ct))
            {
                while (await r.ReadAsync(ct))
                {
                    items.Add(new PosProductDto
                    {
                        Id = Convert.ToInt64(r["id"]),
                        Sku = r["sku"]?.ToString() ?? string.Empty,
                        Barcode = r["barcode"] == DBNull.Value ? null : r["barcode"]?.ToString(),
                        Name = r["name"]?.ToString() ?? string.Empty,
                        Category = r["category"]?.ToString() ?? string.Empty,
                        BrandName = r["brand_name"] == DBNull.Value ? null : r["brand_name"]?.ToString(),
                        Unit = r["unit"]?.ToString() ?? string.Empty,
                        AvailableStock = Convert.ToDecimal(r["available_stock"]),
                        SellingPrice = Convert.ToDecimal(r["selling_price"]),
                        ImageUrl = r["image_url"] == DBNull.Value ? null : r["image_url"]?.ToString(),
                        Status = r["status"]?.ToString() ?? string.Empty
                    });
                }
            }
            return new PosPagedResultDto<PosProductDto>
            {
                Items = items, Page = page, PageSize = pageSize, TotalCount = total,
                TotalPages = total == 0 ? 0 : (int)Math.Ceiling(total / (double)pageSize)
            };
        }

        public async Task<PosProductDto?> GetProductByBarcodeAsync(long vendorId, string barcode, CancellationToken ct = default)
        {
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand("CALL sp_pos_product_by_barcode_get(@vid, @code);", conn);
            cmd.Parameters.AddWithValue("@vid", vendorId);
            cmd.Parameters.AddWithValue("@code", barcode.Trim());
            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (!await r.ReadAsync(ct)) return null;
            return new PosProductDto
            {
                Id = Convert.ToInt64(r["id"]),
                Sku = r["sku"]?.ToString() ?? string.Empty,
                Barcode = r["barcode"] == DBNull.Value ? null : r["barcode"]?.ToString(),
                Name = r["name"]?.ToString() ?? string.Empty,
                Category = r["category"]?.ToString() ?? string.Empty,
                BrandName = r["brand_name"] == DBNull.Value ? null : r["brand_name"]?.ToString(),
                Unit = r["unit"]?.ToString() ?? string.Empty,
                AvailableStock = Convert.ToDecimal(r["available_stock"]),
                SellingPrice = Convert.ToDecimal(r["selling_price"]),
                ImageUrl = r["image_url"] == DBNull.Value ? null : r["image_url"]?.ToString(),
                Status = r["status"]?.ToString() ?? string.Empty
            };
        }

        public async Task<List<PosCustomerDto>> SearchCustomersAsync(long vendorId, string? search, CancellationToken ct = default)
        {
            var list = new List<PosCustomerDto>();
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand("CALL sp_pos_customers_search(@vid, @q);", conn);
            cmd.Parameters.AddWithValue("@vid", vendorId);
            cmd.Parameters.AddWithValue("@q", (object?)search?.Trim() ?? DBNull.Value);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            while (await r.ReadAsync(ct))
            {
                list.Add(new PosCustomerDto
                {
                    Id = Convert.ToInt64(r["id"]),
                    VendorId = Convert.ToInt64(r["vendor_id"]),
                    LinkedUserId = r["linked_user_id"] == DBNull.Value ? null : Convert.ToInt64(r["linked_user_id"]),
                    CustomerName = r["customer_name"]?.ToString() ?? string.Empty,
                    Mobile = r["mobile"]?.ToString() ?? string.Empty,
                    Email = r["email"] == DBNull.Value ? null : r["email"]?.ToString(),
                    Address = r["address"] == DBNull.Value ? null : r["address"]?.ToString(),
                    Gstin = r["gstin"] == DBNull.Value ? null : r["gstin"]?.ToString(),
                    IsWalkIn = Convert.ToInt32(r["is_walk_in"]) == 1,
                    CreatedAt = Convert.ToDateTime(r["created_at"])
                });
            }
            return list;
        }

        public async Task<PosCustomerDto> CreateCustomerAsync(long vendorId, PosCreateCustomerRequestDto req, CancellationToken ct = default)
        {
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand(
                "INSERT INTO `pos_customers` (`vendor_id`,`customer_name`,`mobile`,`email`,`address`,`gstin`,`is_walk_in`,`created_at`,`updated_at`) " +
                "VALUES (@vid,@name,@mob,@email,@addr,@gst,1,UTC_TIMESTAMP(6),UTC_TIMESTAMP(6)); SELECT LAST_INSERT_ID();", conn);
            cmd.Parameters.AddWithValue("@vid", vendorId);
            cmd.Parameters.AddWithValue("@name", req.CustomerName.Trim());
            cmd.Parameters.AddWithValue("@mob", req.Mobile.Trim());
            cmd.Parameters.AddWithValue("@email", (object?)req.Email?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@addr", (object?)req.Address?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@gst", (object?)req.Gstin?.Trim().ToUpperInvariant() ?? DBNull.Value);
            long id = Convert.ToInt64(await cmd.ExecuteScalarAsync(ct));
            return new PosCustomerDto
            {
                Id = id, VendorId = vendorId, CustomerName = req.CustomerName.Trim(),
                Mobile = req.Mobile.Trim(), Email = req.Email?.Trim(), Address = req.Address?.Trim(),
                Gstin = req.Gstin?.Trim().ToUpperInvariant(), IsWalkIn = true, CreatedAt = DateTime.UtcNow
            };
        }

        public async Task<PosOrderDto> ExecuteCheckoutAsync(long vendorId, long userId, string cashierName, PosCheckoutRequestDto req, CancellationToken ct = default)
        {
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var tx = await conn.BeginTransactionAsync(IsolationLevel.ReadCommitted, ct);

            // Idempotency check
            if (!string.IsNullOrWhiteSpace(req.IdempotencyKey))
            {
                await using var idempCmd = new MySqlCommand(
                    "SELECT `id` FROM `pos_orders` WHERE `vendor_id` = @vid AND `idempotency_key` = @key LIMIT 1;", conn, tx);
                idempCmd.Parameters.AddWithValue("@vid", vendorId);
                idempCmd.Parameters.AddWithValue("@key", req.IdempotencyKey.Trim());
                var existingId = await idempCmd.ExecuteScalarAsync(ct);
                if (existingId != null && existingId != DBNull.Value)
                {
                    await tx.RollbackAsync(ct);
                    return (await GetOrderByIdOrInvoiceAsync(vendorId, existingId.ToString()!, ct))!;
                }
            }

            // Lock & validate each product from shared vendor_finished_products, compute authoritative decimal totals
            var lineSnapshots = new List<(long ProductId, string Code, string Name, string Category, string Unit, decimal Qty, decimal Price, decimal Disc, decimal TaxRate, decimal TaxAmt, decimal LineTotal, decimal Before, decimal After)>();
            decimal subtotal = 0m;
            decimal taxTotal = 0m;
            decimal itemDiscountTotal = 0m;

            foreach (var item in req.Items)
            {
                decimal stockBefore, unitPrice;
                string code, name, cat, unit;

                if (vendorId <= 0)
                {
                    long retailStoreId;
                    await using (var lockCmd = new MySqlCommand(
                        "SELECT `store_id`, `sku`, `product_name`, `category`, `unit`, `available_stock`, `selling_price` " +
                        "FROM `pos_retail_products` WHERE `id` = @pid AND `owner_user_id` = @uid AND `status` = 'Active' FOR UPDATE;", conn, tx))
                    {
                        lockCmd.Parameters.AddWithValue("@pid", item.ProductId);
                        lockCmd.Parameters.AddWithValue("@uid", userId);
                        await using var r = await lockCmd.ExecuteReaderAsync(ct);
                        if (!await r.ReadAsync(ct))
                            throw new InvalidOperationException($"404|Product #{item.ProductId} not found or inactive for this store.");
                        retailStoreId = Convert.ToInt64(r["store_id"]);
                        code = r["sku"]?.ToString() ?? string.Empty;
                        name = r["product_name"]?.ToString() ?? string.Empty;
                        cat = r["category"] == DBNull.Value ? string.Empty : r["category"]?.ToString() ?? string.Empty;
                        unit = r["unit"]?.ToString() ?? "Kg";
                        stockBefore = Convert.ToDecimal(r["available_stock"]);
                        unitPrice = Convert.ToDecimal(r["selling_price"]);
                    }

                    if (stockBefore < item.Quantity)
                        throw new InvalidOperationException($"409|Insufficient stock for {name}. Available: {stockBefore:0.##} {unit}.");

                    await using (var updCmd = new MySqlCommand(
                        "UPDATE `pos_retail_products` SET `physical_stock` = `physical_stock` - @qty, `available_stock` = `available_stock` - @qty, `updated_at` = UTC_TIMESTAMP(6) " +
                        "WHERE `id` = @pid AND `owner_user_id` = @uid AND `available_stock` >= @qty;", conn, tx))
                    {
                        updCmd.Parameters.AddWithValue("@qty", item.Quantity);
                        updCmd.Parameters.AddWithValue("@pid", item.ProductId);
                        updCmd.Parameters.AddWithValue("@uid", userId);
                        int rows = await updCmd.ExecuteNonQueryAsync(ct);
                        if (rows == 0) throw new InvalidOperationException($"409|Concurrent stock conflict for {name}.");
                    }

                    await using (var movCmd = new MySqlCommand(
                        "INSERT INTO `pos_retail_stock_movements` (`store_id`, `product_id`, `movement_type`, `quantity_delta`, `reference_id`, `notes`) " +
                        "VALUES (@sid, @pid, 'SALE', @delta, @ref, 'POS checkout sale');", conn, tx))
                    {
                        movCmd.Parameters.AddWithValue("@sid", retailStoreId);
                        movCmd.Parameters.AddWithValue("@pid", item.ProductId);
                        movCmd.Parameters.AddWithValue("@delta", -item.Quantity);
                        movCmd.Parameters.AddWithValue("@ref", (object?)req.IdempotencyKey ?? "POS-SALE");
                        await movCmd.ExecuteNonQueryAsync(ct);
                    }
                }
                else
                {
                    await using (var lockCmd = new MySqlCommand(
                        "SELECT `ProductCode`, `ProductName`, `Category`, `Unit`, `AvailableQuantity`, `SellingPrice` " +
                        "FROM `vendor_finished_products` WHERE `Id` = @pid AND `VendorId` = @vid AND LOWER(TRIM(COALESCE(`Status`,''))) = 'active' FOR UPDATE;", conn, tx))
                    {
                        lockCmd.Parameters.AddWithValue("@pid", item.ProductId);
                        lockCmd.Parameters.AddWithValue("@vid", vendorId);
                        await using var r = await lockCmd.ExecuteReaderAsync(ct);
                        if (!await r.ReadAsync(ct))
                            throw new InvalidOperationException($"404|Product #{item.ProductId} not found or inactive for this store.");
                        code = r["ProductCode"]?.ToString() ?? string.Empty;
                        name = r["ProductName"]?.ToString() ?? string.Empty;
                        cat = r["Category"]?.ToString() ?? string.Empty;
                        unit = r["Unit"]?.ToString() ?? string.Empty;
                        stockBefore = Convert.ToDecimal(r["AvailableQuantity"]);
                        unitPrice = Convert.ToDecimal(r["SellingPrice"]);
                    }

                    if (stockBefore < item.Quantity)
                        throw new InvalidOperationException($"409|Insufficient stock for {name}. Available: {stockBefore:0.##} {unit}.");

                    // Atomic conditional deduction
                    await using (var updCmd = new MySqlCommand(
                        "UPDATE `vendor_finished_products` SET `AvailableQuantity` = `AvailableQuantity` - @qty, `SoldQuantity` = `SoldQuantity` + @qty, `UpdatedAt` = UTC_TIMESTAMP(6) " +
                        "WHERE `Id` = @pid AND `VendorId` = @vid AND `AvailableQuantity` >= @qty;", conn, tx))
                    {
                        updCmd.Parameters.AddWithValue("@qty", item.Quantity);
                        updCmd.Parameters.AddWithValue("@pid", item.ProductId);
                        updCmd.Parameters.AddWithValue("@vid", vendorId);
                        int rows = await updCmd.ExecuteNonQueryAsync(ct);
                        if (rows == 0) throw new InvalidOperationException($"409|Concurrent stock conflict for {name}.");
                    }
                }

                decimal rawLine = Math.Round(unitPrice * item.Quantity, 2, MidpointRounding.AwayFromZero);
                decimal disc = Math.Clamp(Math.Round(item.DiscountAmount, 2, MidpointRounding.AwayFromZero), 0m, rawLine);
                decimal taxable = rawLine - disc;
                decimal rate = Math.Clamp(item.TaxRate, 0m, 28m);
                decimal taxAmt = Math.Round(taxable * (rate / 100m), 2, MidpointRounding.AwayFromZero);
                decimal lineTotal = taxable + taxAmt;

                subtotal += rawLine;
                itemDiscountTotal += disc;
                taxTotal += taxAmt;
                lineSnapshots.Add((item.ProductId, code, name, cat, unit, item.Quantity, unitPrice, disc, rate, taxAmt, lineTotal, stockBefore, stockBefore - item.Quantity));
            }

            decimal orderDiscount = Math.Clamp(Math.Round(req.DiscountAmount, 2, MidpointRounding.AwayFromZero), 0m, Math.Max(0m, subtotal - itemDiscountTotal));
            decimal totalDiscount = itemDiscountTotal + orderDiscount;
            decimal addCharges = Math.Max(0m, Math.Round(req.AdditionalCharges, 2, MidpointRounding.AwayFromZero));
            decimal grandTotal = Math.Max(0m, subtotal - totalDiscount + taxTotal + addCharges);

            // Concurrency-safe invoice sequence (POS-000001)
            await using (var initSeq = new MySqlCommand("INSERT IGNORE INTO `pos_invoice_sequences` (`vendor_id`,`next_seq`) VALUES (@vid, 1);", conn, tx))
            {
                initSeq.Parameters.AddWithValue("@vid", vendorId);
                await initSeq.ExecuteNonQueryAsync(ct);
            }
            long seq;
            await using (var getSeq = new MySqlCommand("SELECT `next_seq` FROM `pos_invoice_sequences` WHERE `vendor_id` = @vid FOR UPDATE;", conn, tx))
            {
                getSeq.Parameters.AddWithValue("@vid", vendorId);
                seq = Convert.ToInt64(await getSeq.ExecuteScalarAsync(ct));
            }
            string invoiceNumber = $"POS-{seq:D6}";
            await using (var incSeq = new MySqlCommand("UPDATE `pos_invoice_sequences` SET `next_seq` = `next_seq` + 1 WHERE `vendor_id` = @vid;", conn, tx))
            {
                incSeq.Parameters.AddWithValue("@vid", vendorId);
                await incSeq.ExecuteNonQueryAsync(ct);
            }

            // Payment rules: NEVER auto-verify UPI/BankTransfer UTRs; Cash is cashier-confirmed
            string method = string.IsNullOrWhiteSpace(req.PaymentMethod) ? "Cash" : req.PaymentMethod.Trim();
            decimal payAmt = req.PaymentAmount > 0 ? Math.Min(grandTotal, Math.Round(req.PaymentAmount, 2, MidpointRounding.AwayFromZero)) : grandTotal;
            decimal verifiedPaid = 0m;
            decimal pendingVer = 0m;
            string pStatus;
            string attemptStatus;
            decimal received = 0m;
            decimal change = 0m;

            if (string.Equals(method, "Cash", StringComparison.OrdinalIgnoreCase))
            {
                received = req.ReceivedAmount >= payAmt ? Math.Round(req.ReceivedAmount, 2, MidpointRounding.AwayFromZero) : payAmt;
                change = Math.Max(0m, received - payAmt);
                verifiedPaid = payAmt;
                attemptStatus = "Verified";
                pStatus = verifiedPaid >= grandTotal ? "Paid" : "Partially Paid";
            }
            else
            {
                pendingVer = payAmt;
                attemptStatus = "Pending Verification";
                pStatus = "Pending Verification";
            }

            decimal remaining = Math.Max(0m, grandTotal - verifiedPaid);
            string custName = string.IsNullOrWhiteSpace(req.CustomerName) ? "Walk-in Customer" : req.CustomerName.Trim();

            long orderId;
            await using (var insOrd = new MySqlCommand(
                "INSERT INTO `pos_orders` (`vendor_id`,`store_id`,`cashier_user_id`,`pos_customer_id`,`customer_name`,`customer_mobile`,`invoice_number`,`order_source`,`idempotency_key`," +
                "`subtotal`,`discount_amount`,`tax_amount`,`additional_charges`,`grand_total`,`verified_paid_amount`,`pending_verification_amount`,`remaining_balance`,`payment_status`,`order_status`,`notes`) " +
                "VALUES (@vid,@sid,@cid,@pcid,@cname,@cmob,@inv,'POS',@idemp,@sub,@disc,@tax,@chg,@gt,@vp,@pv,@rem,@ps,'Completed',@notes); SELECT LAST_INSERT_ID();", conn, tx))
            {
                insOrd.Parameters.AddWithValue("@vid", vendorId);
                insOrd.Parameters.AddWithValue("@sid", (object?)req.StoreId ?? DBNull.Value);
                insOrd.Parameters.AddWithValue("@cid", userId);
                insOrd.Parameters.AddWithValue("@pcid", (object?)req.PosCustomerId ?? DBNull.Value);
                insOrd.Parameters.AddWithValue("@cname", custName);
                insOrd.Parameters.AddWithValue("@cmob", (object?)req.CustomerMobile?.Trim() ?? DBNull.Value);
                insOrd.Parameters.AddWithValue("@inv", invoiceNumber);
                insOrd.Parameters.AddWithValue("@idemp", string.IsNullOrWhiteSpace(req.IdempotencyKey) ? DBNull.Value : req.IdempotencyKey.Trim());
                insOrd.Parameters.AddWithValue("@sub", subtotal);
                insOrd.Parameters.AddWithValue("@disc", totalDiscount);
                insOrd.Parameters.AddWithValue("@tax", taxTotal);
                insOrd.Parameters.AddWithValue("@chg", addCharges);
                insOrd.Parameters.AddWithValue("@gt", grandTotal);
                insOrd.Parameters.AddWithValue("@vp", verifiedPaid);
                insOrd.Parameters.AddWithValue("@pv", pendingVer);
                insOrd.Parameters.AddWithValue("@rem", remaining);
                insOrd.Parameters.AddWithValue("@ps", pStatus);
                insOrd.Parameters.AddWithValue("@notes", (object?)req.Notes?.Trim() ?? DBNull.Value);
                orderId = Convert.ToInt64(await insOrd.ExecuteScalarAsync(ct));
            }

            foreach (var l in lineSnapshots)
            {
                await using (var insItem = new MySqlCommand(
                    "INSERT INTO `pos_order_items` (`pos_order_id`,`product_id`,`product_code`,`product_name`,`category`,`unit`,`quantity`,`unit_price`,`discount_amount`,`tax_rate`,`tax_amount`,`line_total`) " +
                    "VALUES (@oid,@pid,@code,@name,@cat,@unit,@qty,@price,@disc,@rate,@tax,@lt);", conn, tx))
                {
                    insItem.Parameters.AddWithValue("@oid", orderId);
                    insItem.Parameters.AddWithValue("@pid", l.ProductId);
                    insItem.Parameters.AddWithValue("@code", l.Code);
                    insItem.Parameters.AddWithValue("@name", l.Name);
                    insItem.Parameters.AddWithValue("@cat", l.Category);
                    insItem.Parameters.AddWithValue("@unit", l.Unit);
                    insItem.Parameters.AddWithValue("@qty", l.Qty);
                    insItem.Parameters.AddWithValue("@price", l.Price);
                    insItem.Parameters.AddWithValue("@disc", l.Disc);
                    insItem.Parameters.AddWithValue("@rate", l.TaxRate);
                    insItem.Parameters.AddWithValue("@tax", l.TaxAmt);
                    insItem.Parameters.AddWithValue("@lt", l.LineTotal);
                    await insItem.ExecuteNonQueryAsync(ct);
                }

                await using (var insMov = new MySqlCommand(
                    "INSERT INTO `pos_stock_movements` (`vendor_id`,`product_id`,`movement_type`,`quantity_delta`,`stock_before`,`stock_after`,`reference_type`,`reference_id`,`performed_by_user_id`,`notes`) " +
                    "VALUES (@vid,@pid,'POS_SALE',@delta,@before,@after,'POS_ORDER',@inv,@uid,'POS checkout deduction');", conn, tx))
                {
                    insMov.Parameters.AddWithValue("@vid", vendorId);
                    insMov.Parameters.AddWithValue("@pid", l.ProductId);
                    insMov.Parameters.AddWithValue("@delta", -l.Qty);
                    insMov.Parameters.AddWithValue("@before", l.Before);
                    insMov.Parameters.AddWithValue("@after", l.After);
                    insMov.Parameters.AddWithValue("@inv", invoiceNumber);
                    insMov.Parameters.AddWithValue("@uid", userId);
                    await insMov.ExecuteNonQueryAsync(ct);
                }
            }

            if (payAmt > 0)
            {
                string? cleanRef = string.IsNullOrWhiteSpace(req.TransactionReference) ? null : req.TransactionReference.Trim();
                await using var insPay = new MySqlCommand(
                    "INSERT INTO `pos_payments` (`pos_order_id`,`vendor_id`,`payment_method`,`amount`,`received_amount`,`change_amount`,`transaction_reference`,`verification_status`,`recorded_by_user_id`,`verified_by_user_id`,`verified_at`,`idempotency_key`) " +
                    "VALUES (@oid,@vid,@pm,@amt,@rec,@chg,@ref,@vs,@uid,@vuid,@vat,@idemp);", conn, tx);
                insPay.Parameters.AddWithValue("@oid", orderId);
                insPay.Parameters.AddWithValue("@vid", vendorId);
                insPay.Parameters.AddWithValue("@pm", method);
                insPay.Parameters.AddWithValue("@amt", payAmt);
                insPay.Parameters.AddWithValue("@rec", received);
                insPay.Parameters.AddWithValue("@chg", change);
                insPay.Parameters.AddWithValue("@ref", (object?)cleanRef ?? DBNull.Value);
                insPay.Parameters.AddWithValue("@vs", attemptStatus);
                insPay.Parameters.AddWithValue("@uid", userId);
                insPay.Parameters.AddWithValue("@vuid", attemptStatus == "Verified" ? userId : DBNull.Value);
                insPay.Parameters.AddWithValue("@vat", attemptStatus == "Verified" ? DateTime.UtcNow : DBNull.Value);
                insPay.Parameters.AddWithValue("@idemp", string.IsNullOrWhiteSpace(req.IdempotencyKey) ? DBNull.Value : req.IdempotencyKey.Trim());
                await insPay.ExecuteNonQueryAsync(ct);
            }

            await using (var audit = new MySqlCommand(
                "INSERT INTO `pos_audit_logs` (`vendor_id`,`user_id`,`action`,`entity_type`,`entity_id`,`details`) VALUES (@vid,@uid,'POS_CHECKOUT','pos_orders',@inv,@det);", conn, tx))
            {
                audit.Parameters.AddWithValue("@vid", vendorId);
                audit.Parameters.AddWithValue("@uid", userId);
                audit.Parameters.AddWithValue("@inv", invoiceNumber);
                audit.Parameters.AddWithValue("@det", $"Cashier={cashierName}; Method={method}; Total={grandTotal:0.00}; Status={pStatus}");
                await audit.ExecuteNonQueryAsync(ct);
            }

            await tx.CommitAsync(ct);
            return (await GetOrderByIdOrInvoiceAsync(vendorId, orderId.ToString(), ct))!;
        }

        public async Task<PosPagedResultDto<PosOrderDto>> GetOrdersAsync(long vendorId, string? search, int page, int pageSize, CancellationToken ct = default)
        {
            var items = new List<PosOrderDto>();
            int total = 0;
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand("CALL sp_pos_orders_get(@vid, @q, @page, @size);", conn);
            cmd.Parameters.AddWithValue("@vid", vendorId);
            cmd.Parameters.AddWithValue("@q", (object?)search?.Trim() ?? DBNull.Value);
            cmd.Parameters.AddWithValue("@page", page);
            cmd.Parameters.AddWithValue("@size", pageSize);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (await r.ReadAsync(ct)) total = Convert.ToInt32(r["total_count"]);
            if (await r.NextResultAsync(ct))
            {
                while (await r.ReadAsync(ct))
                {
                    items.Add(new PosOrderDto
                    {
                        Id = Convert.ToInt64(r["id"]),
                        InvoiceNumber = r["invoice_number"]?.ToString() ?? string.Empty,
                        OrderSource = r["order_source"]?.ToString() ?? "POS",
                        CustomerName = r["customer_name"]?.ToString() ?? string.Empty,
                        CustomerMobile = r["customer_mobile"] == DBNull.Value ? null : r["customer_mobile"]?.ToString(),
                        Subtotal = Convert.ToDecimal(r["subtotal"]),
                        DiscountAmount = Convert.ToDecimal(r["discount_amount"]),
                        TaxAmount = Convert.ToDecimal(r["tax_amount"]),
                        AdditionalCharges = Convert.ToDecimal(r["additional_charges"]),
                        GrandTotal = Convert.ToDecimal(r["grand_total"]),
                        VerifiedPaidAmount = Convert.ToDecimal(r["verified_paid_amount"]),
                        PendingVerificationAmount = Convert.ToDecimal(r["pending_verification_amount"]),
                        RemainingBalance = Convert.ToDecimal(r["remaining_balance"]),
                        PaymentStatus = r["payment_status"]?.ToString() ?? string.Empty,
                        OrderStatus = r["order_status"]?.ToString() ?? string.Empty,
                        CashierUserId = Convert.ToInt64(r["cashier_user_id"]),
                        CreatedAt = Convert.ToDateTime(r["created_at"])
                    });
                }
            }
            return new PosPagedResultDto<PosOrderDto>
            {
                Items = items, Page = page, PageSize = pageSize, TotalCount = total,
                TotalPages = total == 0 ? 0 : (int)Math.Ceiling(total / (double)pageSize)
            };
        }

        public async Task<PosOrderDto?> GetOrderByIdOrInvoiceAsync(long vendorId, string idOrInvoice, CancellationToken ct = default)
        {
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            bool isNum = long.TryParse(idOrInvoice.Trim(), out long numericId);
            PosOrderDto? order = null;

            await using (var cmd = new MySqlCommand(
                "SELECT o.*, u.`FullName` AS `cashier_name` FROM `pos_orders` o LEFT JOIN `Users` u ON u.`Id` = o.`cashier_user_id` " +
                "WHERE o.`vendor_id` = @vid AND (" + (isNum ? "o.`id` = @nid OR " : "") + "LOWER(o.`invoice_number`) = LOWER(@code)) LIMIT 1;", conn))
            {
                cmd.Parameters.AddWithValue("@vid", vendorId);
                if (isNum) cmd.Parameters.AddWithValue("@nid", numericId);
                cmd.Parameters.AddWithValue("@code", idOrInvoice.Trim());
                await using var r = await cmd.ExecuteReaderAsync(ct);
                if (await r.ReadAsync(ct))
                {
                    order = new PosOrderDto
                    {
                        Id = Convert.ToInt64(r["id"]),
                        InvoiceNumber = r["invoice_number"]?.ToString() ?? string.Empty,
                        OrderSource = r["order_source"]?.ToString() ?? "POS",
                        CustomerName = r["customer_name"]?.ToString() ?? string.Empty,
                        CustomerMobile = r["customer_mobile"] == DBNull.Value ? null : r["customer_mobile"]?.ToString(),
                        Subtotal = Convert.ToDecimal(r["subtotal"]),
                        DiscountAmount = Convert.ToDecimal(r["discount_amount"]),
                        TaxAmount = Convert.ToDecimal(r["tax_amount"]),
                        AdditionalCharges = Convert.ToDecimal(r["additional_charges"]),
                        GrandTotal = Convert.ToDecimal(r["grand_total"]),
                        VerifiedPaidAmount = Convert.ToDecimal(r["verified_paid_amount"]),
                        PendingVerificationAmount = Convert.ToDecimal(r["pending_verification_amount"]),
                        RemainingBalance = Convert.ToDecimal(r["remaining_balance"]),
                        PaymentStatus = r["payment_status"]?.ToString() ?? string.Empty,
                        OrderStatus = r["order_status"]?.ToString() ?? string.Empty,
                        CashierUserId = Convert.ToInt64(r["cashier_user_id"]),
                        CashierName = r["cashier_name"] == DBNull.Value ? null : r["cashier_name"]?.ToString(),
                        Notes = r["notes"] == DBNull.Value ? null : r["notes"]?.ToString(),
                        CreatedAt = Convert.ToDateTime(r["created_at"])
                    };
                }
            }

            if (order == null) return null;

            await using (var itemCmd = new MySqlCommand("SELECT * FROM `pos_order_items` WHERE `pos_order_id` = @oid ORDER BY `id`;", conn))
            {
                itemCmd.Parameters.AddWithValue("@oid", order.Id);
                await using var r = await itemCmd.ExecuteReaderAsync(ct);
                while (await r.ReadAsync(ct))
                {
                    order.Items.Add(new PosOrderItemDto
                    {
                        Id = Convert.ToInt64(r["id"]),
                        ProductId = Convert.ToInt64(r["product_id"]),
                        ProductCode = r["product_code"]?.ToString() ?? string.Empty,
                        ProductName = r["product_name"]?.ToString() ?? string.Empty,
                        Category = r["category"] == DBNull.Value ? null : r["category"]?.ToString(),
                        Unit = r["unit"]?.ToString() ?? string.Empty,
                        Quantity = Convert.ToDecimal(r["quantity"]),
                        ReturnedQuantity = Convert.ToDecimal(r["returned_quantity"]),
                        UnitPrice = Convert.ToDecimal(r["unit_price"]),
                        DiscountAmount = Convert.ToDecimal(r["discount_amount"]),
                        TaxRate = Convert.ToDecimal(r["tax_rate"]),
                        TaxAmount = Convert.ToDecimal(r["tax_amount"]),
                        LineTotal = Convert.ToDecimal(r["line_total"])
                    });
                }
            }

            await using (var payCmd = new MySqlCommand("SELECT * FROM `pos_payments` WHERE `pos_order_id` = @oid ORDER BY `id` DESC;", conn))
            {
                payCmd.Parameters.AddWithValue("@oid", order.Id);
                await using var r = await payCmd.ExecuteReaderAsync(ct);
                while (await r.ReadAsync(ct))
                {
                    order.Payments.Add(new PosPaymentDto
                    {
                        Id = Convert.ToInt64(r["id"]),
                        PosOrderId = Convert.ToInt64(r["pos_order_id"]),
                        PaymentMethod = r["payment_method"]?.ToString() ?? string.Empty,
                        Amount = Convert.ToDecimal(r["amount"]),
                        ReceivedAmount = Convert.ToDecimal(r["received_amount"]),
                        ChangeAmount = Convert.ToDecimal(r["change_amount"]),
                        TransactionReference = r["transaction_reference"] == DBNull.Value ? null : r["transaction_reference"]?.ToString(),
                        VerificationStatus = r["verification_status"]?.ToString() ?? string.Empty,
                        RejectionReason = r["rejection_reason"] == DBNull.Value ? null : r["rejection_reason"]?.ToString(),
                        VerifiedAt = r["verified_at"] == DBNull.Value ? null : Convert.ToDateTime(r["verified_at"]),
                        CreatedAt = Convert.ToDateTime(r["created_at"])
                    });
                }
            }

            return order;
        }

        public async Task<PosOrderDto> AddPaymentAsync(long vendorId, long userId, long orderId, PosAddPaymentRequestDto req, CancellationToken ct = default)
        {
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var tx = await conn.BeginTransactionAsync(ct);

            decimal grandTotal, verified, pending;
            await using (var cmd = new MySqlCommand("SELECT `grand_total`,`verified_paid_amount`,`pending_verification_amount` FROM `pos_orders` WHERE `id` = @oid AND `vendor_id` = @vid FOR UPDATE;", conn, tx))
            {
                cmd.Parameters.AddWithValue("@oid", orderId);
                cmd.Parameters.AddWithValue("@vid", vendorId);
                await using var r = await cmd.ExecuteReaderAsync(ct);
                if (!await r.ReadAsync(ct)) throw new InvalidOperationException("404|POS order not found.");
                grandTotal = Convert.ToDecimal(r["grand_total"]);
                verified = Convert.ToDecimal(r["verified_paid_amount"]);
                pending = Convert.ToDecimal(r["pending_verification_amount"]);
            }

            decimal avail = Math.Max(0m, grandTotal - verified - pending);
            if (req.Amount > avail) throw new InvalidOperationException($"400|Payment exceeds available balance ({avail:0.00}).");

            string method = req.PaymentMethod.Trim();
            bool isCash = string.Equals(method, "Cash", StringComparison.OrdinalIgnoreCase);
            decimal rec = isCash && req.ReceivedAmount >= req.Amount ? req.ReceivedAmount : (isCash ? req.Amount : 0m);
            decimal chg = isCash ? Math.Max(0m, rec - req.Amount) : 0m;
            string status = isCash ? "Verified" : "Pending Verification";

            await using (var ins = new MySqlCommand(
                "INSERT INTO `pos_payments` (`pos_order_id`,`vendor_id`,`payment_method`,`amount`,`received_amount`,`change_amount`,`transaction_reference`,`verification_status`,`recorded_by_user_id`,`verified_by_user_id`,`verified_at`,`idempotency_key`) " +
                "VALUES (@oid,@vid,@pm,@amt,@rec,@chg,@ref,@vs,@uid,@vuid,@vat,@idemp);", conn, tx))
            {
                ins.Parameters.AddWithValue("@oid", orderId);
                ins.Parameters.AddWithValue("@vid", vendorId);
                ins.Parameters.AddWithValue("@pm", method);
                ins.Parameters.AddWithValue("@amt", Math.Round(req.Amount, 2, MidpointRounding.AwayFromZero));
                ins.Parameters.AddWithValue("@rec", rec);
                ins.Parameters.AddWithValue("@chg", chg);
                ins.Parameters.AddWithValue("@ref", string.IsNullOrWhiteSpace(req.TransactionReference) ? DBNull.Value : req.TransactionReference.Trim());
                ins.Parameters.AddWithValue("@vs", status);
                ins.Parameters.AddWithValue("@uid", userId);
                ins.Parameters.AddWithValue("@vuid", isCash ? userId : DBNull.Value);
                ins.Parameters.AddWithValue("@vat", isCash ? DateTime.UtcNow : DBNull.Value);
                ins.Parameters.AddWithValue("@idemp", string.IsNullOrWhiteSpace(req.IdempotencyKey) ? DBNull.Value : req.IdempotencyKey.Trim());
                await ins.ExecuteNonQueryAsync(ct);
            }

            await RecalculateOrderPaymentStatusAsync(conn, tx, orderId, vendorId, grandTotal, ct);
            await tx.CommitAsync(ct);
            return (await GetOrderByIdOrInvoiceAsync(vendorId, orderId.ToString(), ct))!;
        }

        public async Task<PosOrderDto> VerifyPaymentAsync(long vendorId, long userId, long paymentId, CancellationToken ct = default)
        {
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var tx = await conn.BeginTransactionAsync(ct);
            long orderId;
            decimal grandTotal;
            await using (var cmd = new MySqlCommand(
                "SELECT p.`pos_order_id`, o.`grand_total` FROM `pos_payments` p INNER JOIN `pos_orders` o ON o.`id` = p.`pos_order_id` " +
                "WHERE p.`id` = @pid AND p.`vendor_id` = @vid FOR UPDATE;", conn, tx))
            {
                cmd.Parameters.AddWithValue("@pid", paymentId);
                cmd.Parameters.AddWithValue("@vid", vendorId);
                await using var r = await cmd.ExecuteReaderAsync(ct);
                if (!await r.ReadAsync(ct)) throw new InvalidOperationException("404|Payment not found.");
                orderId = Convert.ToInt64(r["pos_order_id"]);
                grandTotal = Convert.ToDecimal(r["grand_total"]);
            }

            await using (var upd = new MySqlCommand(
                "UPDATE `pos_payments` SET `verification_status` = 'Verified', `verified_by_user_id` = @uid, `verified_at` = UTC_TIMESTAMP(6) WHERE `id` = @pid AND `vendor_id` = @vid;", conn, tx))
            {
                upd.Parameters.AddWithValue("@uid", userId);
                upd.Parameters.AddWithValue("@pid", paymentId);
                upd.Parameters.AddWithValue("@vid", vendorId);
                await upd.ExecuteNonQueryAsync(ct);
            }

            await RecalculateOrderPaymentStatusAsync(conn, tx, orderId, vendorId, grandTotal, ct);
            await tx.CommitAsync(ct);
            return (await GetOrderByIdOrInvoiceAsync(vendorId, orderId.ToString(), ct))!;
        }

        public async Task<PosOrderDto> RejectPaymentAsync(long vendorId, long userId, long paymentId, string reason, CancellationToken ct = default)
        {
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var tx = await conn.BeginTransactionAsync(ct);
            long orderId;
            decimal grandTotal;
            await using (var cmd = new MySqlCommand(
                "SELECT p.`pos_order_id`, o.`grand_total` FROM `pos_payments` p INNER JOIN `pos_orders` o ON o.`id` = p.`pos_order_id` " +
                "WHERE p.`id` = @pid AND p.`vendor_id` = @vid FOR UPDATE;", conn, tx))
            {
                cmd.Parameters.AddWithValue("@pid", paymentId);
                cmd.Parameters.AddWithValue("@vid", vendorId);
                await using var r = await cmd.ExecuteReaderAsync(ct);
                if (!await r.ReadAsync(ct)) throw new InvalidOperationException("404|Payment not found.");
                orderId = Convert.ToInt64(r["pos_order_id"]);
                grandTotal = Convert.ToDecimal(r["grand_total"]);
            }

            await using (var upd = new MySqlCommand(
                "UPDATE `pos_payments` SET `verification_status` = 'Rejected', `rejection_reason` = @rsn, `verified_by_user_id` = @uid, `verified_at` = UTC_TIMESTAMP(6) WHERE `id` = @pid AND `vendor_id` = @vid;", conn, tx))
            {
                upd.Parameters.AddWithValue("@rsn", reason);
                upd.Parameters.AddWithValue("@uid", userId);
                upd.Parameters.AddWithValue("@pid", paymentId);
                upd.Parameters.AddWithValue("@vid", vendorId);
                await upd.ExecuteNonQueryAsync(ct);
            }

            await RecalculateOrderPaymentStatusAsync(conn, tx, orderId, vendorId, grandTotal, ct);
            await tx.CommitAsync(ct);
            return (await GetOrderByIdOrInvoiceAsync(vendorId, orderId.ToString(), ct))!;
        }

        private static async Task RecalculateOrderPaymentStatusAsync(MySqlConnection conn, MySqlTransaction tx, long orderId, long vendorId, decimal grandTotal, CancellationToken ct)
        {
            decimal verified = 0m, pending = 0m;
            await using (var sumCmd = new MySqlCommand(
                "SELECT COALESCE(SUM(CASE WHEN `verification_status` = 'Verified' THEN `amount` ELSE 0 END), 0), " +
                "COALESCE(SUM(CASE WHEN `verification_status` = 'Pending Verification' THEN `amount` ELSE 0 END), 0) " +
                "FROM `pos_payments` WHERE `pos_order_id` = @oid;", conn, tx))
            {
                sumCmd.Parameters.AddWithValue("@oid", orderId);
                await using var r = await sumCmd.ExecuteReaderAsync(ct);
                if (await r.ReadAsync(ct))
                {
                    verified = Convert.ToDecimal(r[0]);
                    pending = Convert.ToDecimal(r[1]);
                }
            }
            decimal rem = Math.Max(0m, grandTotal - verified);
            string status = verified >= grandTotal && grandTotal > 0 ? "Paid"
                : verified > 0 ? "Partially Paid"
                : pending > 0 ? "Pending Verification" : "Pending";

            await using var upd = new MySqlCommand(
                "UPDATE `pos_orders` SET `verified_paid_amount` = @vp, `pending_verification_amount` = @pv, `remaining_balance` = @rem, `payment_status` = @ps, `updated_at` = UTC_TIMESTAMP(6) WHERE `id` = @oid AND `vendor_id` = @vid;", conn, tx);
            upd.Parameters.AddWithValue("@vp", verified);
            upd.Parameters.AddWithValue("@pv", pending);
            upd.Parameters.AddWithValue("@rem", rem);
            upd.Parameters.AddWithValue("@ps", status);
            upd.Parameters.AddWithValue("@oid", orderId);
            upd.Parameters.AddWithValue("@vid", vendorId);
            await upd.ExecuteNonQueryAsync(ct);
        }

        public async Task<List<PosReturnDto>> GetReturnsAsync(long vendorId, CancellationToken ct = default)
        {
            var list = new List<PosReturnDto>();
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand("CALL sp_pos_returns_get(@vid);", conn);
            cmd.Parameters.AddWithValue("@vid", vendorId);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            while (await r.ReadAsync(ct))
            {
                list.Add(new PosReturnDto
                {
                    Id = Convert.ToInt64(r["id"]),
                    PosOrderId = Convert.ToInt64(r["pos_order_id"]),
                    InvoiceNumber = r["invoice_number"]?.ToString() ?? string.Empty,
                    ReturnNumber = r["return_number"]?.ToString() ?? string.Empty,
                    TotalRefundAmount = Convert.ToDecimal(r["total_refund_amount"]),
                    RefundStatus = r["refund_status"]?.ToString() ?? string.Empty,
                    Reason = r["reason"]?.ToString() ?? string.Empty,
                    CreatedAt = Convert.ToDateTime(r["created_at"])
                });
            }
            return list;
        }

        public async Task<PosReturnDto> CreateReturnAsync(long vendorId, long userId, PosCreateReturnRequestDto req, CancellationToken ct = default)
        {
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var tx = await conn.BeginTransactionAsync(ct);

            long orderId;
            string invoiceNumber;
            await using (var cmd = new MySqlCommand("SELECT `id`, `invoice_number` FROM `pos_orders` WHERE `vendor_id` = @vid AND LOWER(`invoice_number`) = LOWER(@inv) FOR UPDATE;", conn, tx))
            {
                cmd.Parameters.AddWithValue("@vid", vendorId);
                cmd.Parameters.AddWithValue("@inv", req.InvoiceNumber.Trim());
                await using var r = await cmd.ExecuteReaderAsync(ct);
                if (!await r.ReadAsync(ct)) throw new InvalidOperationException("404|POS invoice not found.");
                orderId = Convert.ToInt64(r["id"]);
                invoiceNumber = r["invoice_number"]?.ToString() ?? req.InvoiceNumber.Trim();
            }

            decimal totalRefund = 0m;
            var retItems = new List<(long ItemId, long ProductId, decimal Qty, decimal Refund, bool Restore)>();
            foreach (var ri in req.Items)
            {
                decimal origQty, retQty, lineTotal;
                long productId;
                await using (var cmd = new MySqlCommand("SELECT `product_id`,`quantity`,`returned_quantity`,`line_total` FROM `pos_order_items` WHERE `id` = @iid AND `pos_order_id` = @oid FOR UPDATE;", conn, tx))
                {
                    cmd.Parameters.AddWithValue("@iid", ri.PosOrderItemId);
                    cmd.Parameters.AddWithValue("@oid", orderId);
                    await using var r = await cmd.ExecuteReaderAsync(ct);
                    if (!await r.ReadAsync(ct)) throw new InvalidOperationException("404|Order item not found.");
                    productId = Convert.ToInt64(r["product_id"]);
                    origQty = Convert.ToDecimal(r["quantity"]);
                    retQty = Convert.ToDecimal(r["returned_quantity"]);
                    lineTotal = Convert.ToDecimal(r["line_total"]);
                }
                if (ri.Quantity <= 0 || retQty + ri.Quantity > origQty)
                    throw new InvalidOperationException($"400|Return quantity exceeds remaining returnable quantity ({origQty - retQty:0.##}).");

                decimal refund = origQty > 0 ? Math.Round((lineTotal / origQty) * ri.Quantity, 2, MidpointRounding.AwayFromZero) : 0m;
                totalRefund += refund;
                retItems.Add((ri.PosOrderItemId, productId, ri.Quantity, refund, ri.RestoreToStock));
            }

            string returnNumber = $"RET-{DateTime.UtcNow:yyyyMMddHHmmss}";
            long returnId;
            await using (var insRet = new MySqlCommand(
                "INSERT INTO `pos_sales_returns` (`vendor_id`,`pos_order_id`,`invoice_number`,`return_number`,`total_refund_amount`,`refund_status`,`reason`,`processed_by_user_id`) " +
                "VALUES (@vid,@oid,@inv,@rn,@amt,'Processed',@rsn,@uid); SELECT LAST_INSERT_ID();", conn, tx))
            {
                insRet.Parameters.AddWithValue("@vid", vendorId);
                insRet.Parameters.AddWithValue("@oid", orderId);
                insRet.Parameters.AddWithValue("@inv", invoiceNumber);
                insRet.Parameters.AddWithValue("@rn", returnNumber);
                insRet.Parameters.AddWithValue("@amt", totalRefund);
                insRet.Parameters.AddWithValue("@rsn", req.Reason.Trim());
                insRet.Parameters.AddWithValue("@uid", userId);
                returnId = Convert.ToInt64(await insRet.ExecuteScalarAsync(ct));
            }

            foreach (var it in retItems)
            {
                await using (var u = new MySqlCommand("UPDATE `pos_order_items` SET `returned_quantity` = `returned_quantity` + @q WHERE `id` = @iid;", conn, tx))
                {
                    u.Parameters.AddWithValue("@q", it.Qty);
                    u.Parameters.AddWithValue("@iid", it.ItemId);
                    await u.ExecuteNonQueryAsync(ct);
                }
                await using (var i = new MySqlCommand(
                    "INSERT INTO `pos_sales_return_items` (`return_id`,`pos_order_item_id`,`product_id`,`quantity_returned`,`refund_amount`,`restored_to_stock`) VALUES (@rid,@iid,@pid,@q,@amt,@res);", conn, tx))
                {
                    i.Parameters.AddWithValue("@rid", returnId);
                    i.Parameters.AddWithValue("@iid", it.ItemId);
                    i.Parameters.AddWithValue("@pid", it.ProductId);
                    i.Parameters.AddWithValue("@q", it.Qty);
                    i.Parameters.AddWithValue("@amt", it.Refund);
                    i.Parameters.AddWithValue("@res", it.Restore ? 1 : 0);
                    await i.ExecuteNonQueryAsync(ct);
                }
                if (it.Restore)
                {
                    await using var restock = new MySqlCommand(
                        "UPDATE `vendor_finished_products` SET `AvailableQuantity` = `AvailableQuantity` + @q, `UpdatedAt` = UTC_TIMESTAMP(6) WHERE `Id` = @pid AND `VendorId` = @vid;", conn, tx);
                    restock.Parameters.AddWithValue("@q", it.Qty);
                    restock.Parameters.AddWithValue("@pid", it.ProductId);
                    restock.Parameters.AddWithValue("@vid", vendorId);
                    await restock.ExecuteNonQueryAsync(ct);
                }
            }

            await tx.CommitAsync(ct);
            return new PosReturnDto
            {
                Id = returnId, PosOrderId = orderId, InvoiceNumber = invoiceNumber,
                ReturnNumber = returnNumber, TotalRefundAmount = totalRefund,
                RefundStatus = "Processed", Reason = req.Reason.Trim(), CreatedAt = DateTime.UtcNow
            };
        }

        public async Task<PosDashboardDto> GetDashboardAsync(long vendorId, CancellationToken ct = default)
        {
            var dto = new PosDashboardDto();
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand("CALL sp_pos_dashboard_get(@vid, @today);", conn);
            cmd.Parameters.AddWithValue("@vid", vendorId);
            cmd.Parameters.AddWithValue("@today", DateTime.UtcNow.Date);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (await r.ReadAsync(ct))
            {
                dto.TodayPosSales = Convert.ToDecimal(r["today_pos_sales"]);
                dto.TodayOrders = Convert.ToInt32(r["today_orders"]);
                dto.TotalOrders = Convert.ToInt32(r["total_orders"]);
                dto.PendingAmount = Convert.ToDecimal(r["pending_amount"]);
                dto.LowStockCount = Convert.ToInt32(r["low_stock_count"]);
                dto.OutOfStockCount = Convert.ToInt32(r["out_of_stock_count"]);
            }
            if (await r.NextResultAsync(ct))
            {
                while (await r.ReadAsync(ct))
                {
                    var m = r["method"]?.ToString() ?? string.Empty;
                    var t = Convert.ToDecimal(r["verified_total"]);
                    if (m == "cash") dto.CashCollections = t;
                    else if (m == "upi") dto.UpiCollections = t;
                    else if (m.Contains("bank")) dto.BankCollections = t;
                    else if (m == "card") dto.CardCollections = t;
                }
            }
            return dto;
        }

        public async Task<List<PosPendingPricingDto>> GetPendingPricingAsync(long ownerUserId, CancellationToken ct = default)
        {
            var list = new List<PosPendingPricingDto>();
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand(
                "SELECT `id`, `store_id`, `source_type`, `source_order_id`, `seller_name`, `product_name`, `category`, `unit`, " +
                "`received_qty`, `purchase_price`, `mrp`, `selling_price`, `gst_percentage`, `barcode`, `image_url`, `status`, `delivery_date` " +
                "FROM `pos_pending_pricing` WHERE `owner_user_id` = @uid AND `status` <> 'Activated' ORDER BY `created_at` DESC;", conn);
            cmd.Parameters.AddWithValue("@uid", ownerUserId);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            while (await r.ReadAsync(ct))
            {
                list.Add(new PosPendingPricingDto
                {
                    Id = Convert.ToInt64(r["id"]),
                    StoreId = Convert.ToInt64(r["store_id"]),
                    SourceType = r["source_type"]?.ToString() ?? "ARPPB_FARMER",
                    SourceOrderId = r["source_order_id"] == DBNull.Value ? null : r["source_order_id"]?.ToString(),
                    SellerName = r["seller_name"] == DBNull.Value ? null : r["seller_name"]?.ToString(),
                    ProductName = r["product_name"]?.ToString() ?? string.Empty,
                    Category = r["category"] == DBNull.Value ? null : r["category"]?.ToString(),
                    Unit = r["unit"]?.ToString() ?? "Kg",
                    ReceivedQty = Convert.ToDecimal(r["received_qty"]),
                    PurchasePrice = Convert.ToDecimal(r["purchase_price"]),
                    Mrp = Convert.ToDecimal(r["mrp"]),
                    SellingPrice = Convert.ToDecimal(r["selling_price"]),
                    GstPercentage = Convert.ToDecimal(r["gst_percentage"]),
                    Barcode = r["barcode"] == DBNull.Value ? null : r["barcode"]?.ToString(),
                    ImageUrl = r["image_url"] == DBNull.Value ? null : r["image_url"]?.ToString(),
                    Status = r["status"]?.ToString() ?? "Pending Pricing",
                    DeliveryDate = r["delivery_date"] == DBNull.Value ? null : Convert.ToDateTime(r["delivery_date"])
                });
            }
            return list;
        }

        public async Task<PosPendingPricingSummaryDto> GetPendingPricingSummaryAsync(long ownerUserId, CancellationToken ct = default)
        {
            var summary = new PosPendingPricingSummaryDto();
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand(
                "SELECT COUNT(*) AS cnt, COALESCE(SUM(`received_qty` * `purchase_price`), 0) AS val, " +
                "COALESCE(SUM(CASE WHEN DATE(`created_at`) = CURDATE() THEN 1 ELSE 0 END), 0) AS today_cnt, " +
                "COALESCE(SUM(CASE WHEN `selling_price` > 0 THEN 1 ELSE 0 END), 0) AS ready_cnt " +
                "FROM `pos_pending_pricing` WHERE `owner_user_id` = @uid AND `status` <> 'Activated';", conn);
            cmd.Parameters.AddWithValue("@uid", ownerUserId);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            if (await r.ReadAsync(ct))
            {
                summary.PendingProducts = Convert.ToInt32(r["cnt"]);
                summary.PendingPurchaseValue = Convert.ToDecimal(r["val"]);
                summary.ReceivedToday = Convert.ToInt32(r["today_cnt"]);
                summary.ReadyToActivate = Convert.ToInt32(r["ready_cnt"]);
            }
            return summary;
        }

        public async Task<PosRetailProductDto> ActivatePendingPricingAsync(long ownerUserId, long pendingId, PosActivatePendingPricingRequestDto request, CancellationToken ct = default)
        {
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var tx = await conn.BeginTransactionAsync(ct);

            long storeId; string sourceType; string prodName; string? category; string unit;
            decimal qty; decimal purchasePrice; string? imageUrl; string? orderId;
            await using (var sel = new MySqlCommand(
                "SELECT `store_id`, `source_type`, `product_name`, `category`, `unit`, `received_qty`, `purchase_price`, `image_url`, `source_order_id`, `status` " +
                "FROM `pos_pending_pricing` WHERE `id` = @id AND `owner_user_id` = @uid FOR UPDATE;", conn, tx))
            {
                sel.Parameters.AddWithValue("@id", pendingId);
                sel.Parameters.AddWithValue("@uid", ownerUserId);
                await using var r = await sel.ExecuteReaderAsync(ct);
                if (!await r.ReadAsync(ct)) throw new InvalidOperationException("404|Pending pricing item not found.");
                if (string.Equals(r["status"]?.ToString(), "Activated", StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("409|This item has already been activated.");
                storeId = Convert.ToInt64(r["store_id"]);
                sourceType = r["source_type"]?.ToString() ?? "ARPPB_FARMER";
                prodName = r["product_name"]?.ToString() ?? "Product";
                category = string.IsNullOrWhiteSpace(request.Category) ? (r["category"] == DBNull.Value ? null : r["category"]?.ToString()) : request.Category.Trim();
                unit = r["unit"]?.ToString() ?? "Kg";
                qty = Convert.ToDecimal(r["received_qty"]);
                purchasePrice = Convert.ToDecimal(r["purchase_price"]);
                imageUrl = r["image_url"] == DBNull.Value ? null : r["image_url"]?.ToString();
                orderId = r["source_order_id"] == DBNull.Value ? null : r["source_order_id"]?.ToString();
            }

            var sku = string.IsNullOrWhiteSpace(request.Sku) ? $"SKU-{storeId}-{pendingId}" : request.Sku.Trim();
            long productId;
            await using (var ins = new MySqlCommand(
                "INSERT INTO `pos_retail_products` (`store_id`, `owner_user_id`, `source_type`, `sku`, `barcode`, `product_name`, `category`, `unit`, `purchase_price`, `mrp`, `selling_price`, `gst_percentage`, `physical_stock`, `pending_pricing_stock`, `available_stock`, `image_url`, `status`) " +
                "VALUES (@sid, @uid, @src, @sku, @bc, @name, @cat, @unit, @pp, @mrp, @sp, @gst, @qty, 0, @qty, @img, 'Active'); SELECT LAST_INSERT_ID();", conn, tx))
            {
                ins.Parameters.AddWithValue("@sid", storeId);
                ins.Parameters.AddWithValue("@uid", ownerUserId);
                ins.Parameters.AddWithValue("@src", sourceType);
                ins.Parameters.AddWithValue("@sku", sku);
                ins.Parameters.AddWithValue("@bc", (object?)request.Barcode?.Trim() ?? DBNull.Value);
                ins.Parameters.AddWithValue("@name", prodName);
                ins.Parameters.AddWithValue("@cat", (object?)category ?? DBNull.Value);
                ins.Parameters.AddWithValue("@unit", unit);
                ins.Parameters.AddWithValue("@pp", purchasePrice);
                ins.Parameters.AddWithValue("@mrp", request.Mrp > 0 ? request.Mrp : request.SellingPrice);
                ins.Parameters.AddWithValue("@sp", request.SellingPrice);
                ins.Parameters.AddWithValue("@gst", request.GstPercentage);
                ins.Parameters.AddWithValue("@qty", qty);
                ins.Parameters.AddWithValue("@img", (object?)imageUrl ?? DBNull.Value);
                productId = Convert.ToInt64(await ins.ExecuteScalarAsync(ct));
            }

            await using (var upd = new MySqlCommand(
                "UPDATE `pos_pending_pricing` SET `status` = 'Activated', `selling_price` = @sp, `mrp` = @mrp, `gst_percentage` = @gst, `barcode` = @bc, `activated_product_id` = @pid WHERE `id` = @id;", conn, tx))
            {
                upd.Parameters.AddWithValue("@sp", request.SellingPrice);
                upd.Parameters.AddWithValue("@mrp", request.Mrp > 0 ? request.Mrp : request.SellingPrice);
                upd.Parameters.AddWithValue("@gst", request.GstPercentage);
                upd.Parameters.AddWithValue("@bc", (object?)request.Barcode?.Trim() ?? DBNull.Value);
                upd.Parameters.AddWithValue("@pid", productId);
                upd.Parameters.AddWithValue("@id", pendingId);
                await upd.ExecuteNonQueryAsync(ct);
            }

            await using (var mov = new MySqlCommand(
                "INSERT INTO `pos_retail_stock_movements` (`store_id`, `product_id`, `movement_type`, `quantity_delta`, `reference_id`, `notes`) " +
                "VALUES (@sid, @pid, 'ACTIVATION', @qty, @ref, 'Activated from Pending Pricing');", conn, tx))
            {
                mov.Parameters.AddWithValue("@sid", storeId);
                mov.Parameters.AddWithValue("@pid", productId);
                mov.Parameters.AddWithValue("@qty", qty);
                mov.Parameters.AddWithValue("@ref", (object?)orderId ?? $"PP-{pendingId}");
                await mov.ExecuteNonQueryAsync(ct);
            }

            await tx.CommitAsync(ct);

            return new PosRetailProductDto
            {
                Id = productId,
                StoreId = storeId,
                SourceType = sourceType,
                Sku = sku,
                Barcode = request.Barcode?.Trim(),
                ProductName = prodName,
                Category = category,
                Unit = unit,
                PurchasePrice = purchasePrice,
                Mrp = request.Mrp > 0 ? request.Mrp : request.SellingPrice,
                SellingPrice = request.SellingPrice,
                GstPercentage = request.GstPercentage,
                PhysicalStock = qty,
                PendingPricingStock = 0,
                AvailableStock = qty,
                ImageUrl = imageUrl,
                Status = "Active"
            };
        }

        public async Task<List<PosRetailProductDto>> GetRetailProductsAsync(long ownerUserId, string? search, CancellationToken ct = default)
        {
            var list = new List<PosRetailProductDto>();
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);
            await using var cmd = new MySqlCommand(
                "SELECT `id`, `store_id`, `source_type`, `sku`, `barcode`, `product_name`, `brand`, `category`, `unit`, " +
                "`purchase_price`, `mrp`, `selling_price`, `gst_percentage`, `physical_stock`, `pending_pricing_stock`, " +
                "`available_stock`, `min_stock`, `supplier_name`, `batch_number`, `expiry_date`, `image_url`, `status` " +
                "FROM `pos_retail_products` WHERE `owner_user_id` = @uid AND (@s = '' OR `product_name` LIKE CONCAT('%', @s, '%') OR `sku` LIKE CONCAT('%', @s, '%') OR `barcode` LIKE CONCAT('%', @s, '%')) " +
                "ORDER BY `id` DESC;", conn);
            cmd.Parameters.AddWithValue("@uid", ownerUserId);
            cmd.Parameters.AddWithValue("@s", search?.Trim() ?? string.Empty);
            await using var r = await cmd.ExecuteReaderAsync(ct);
            while (await r.ReadAsync(ct))
            {
                list.Add(new PosRetailProductDto
                {
                    Id = Convert.ToInt64(r["id"]),
                    StoreId = Convert.ToInt64(r["store_id"]),
                    SourceType = r["source_type"]?.ToString() ?? "MANUAL",
                    Sku = r["sku"]?.ToString() ?? string.Empty,
                    Barcode = r["barcode"] == DBNull.Value ? null : r["barcode"]?.ToString(),
                    ProductName = r["product_name"]?.ToString() ?? string.Empty,
                    Brand = r["brand"] == DBNull.Value ? null : r["brand"]?.ToString(),
                    Category = r["category"] == DBNull.Value ? null : r["category"]?.ToString(),
                    Unit = r["unit"]?.ToString() ?? "Kg",
                    PurchasePrice = Convert.ToDecimal(r["purchase_price"]),
                    Mrp = Convert.ToDecimal(r["mrp"]),
                    SellingPrice = Convert.ToDecimal(r["selling_price"]),
                    GstPercentage = Convert.ToDecimal(r["gst_percentage"]),
                    PhysicalStock = Convert.ToDecimal(r["physical_stock"]),
                    PendingPricingStock = Convert.ToDecimal(r["pending_pricing_stock"]),
                    AvailableStock = Convert.ToDecimal(r["available_stock"]),
                    MinStock = Convert.ToDecimal(r["min_stock"]),
                    SupplierName = r["supplier_name"] == DBNull.Value ? null : r["supplier_name"]?.ToString(),
                    BatchNumber = r["batch_number"] == DBNull.Value ? null : r["batch_number"]?.ToString(),
                    ExpiryDate = r["expiry_date"] == DBNull.Value ? null : Convert.ToDateTime(r["expiry_date"]),
                    ImageUrl = r["image_url"] == DBNull.Value ? null : r["image_url"]?.ToString(),
                    Status = r["status"]?.ToString() ?? "Active"
                });
            }
            return list;
        }

        public async Task<PosRetailProductDto> CreateRetailProductAsync(long ownerUserId, PosCreateRetailProductRequestDto request, CancellationToken ct = default)
        {
            await using var conn = new MySqlConnection(ConnStr);
            await conn.OpenAsync(ct);

            long storeId = 0;
            await using (var sCmd = new MySqlCommand("SELECT `id` FROM `pos_independent_stores` WHERE `owner_user_id` = @uid AND `is_active` = 1 ORDER BY `id` ASC LIMIT 1;", conn))
            {
                sCmd.Parameters.AddWithValue("@uid", ownerUserId);
                var val = await sCmd.ExecuteScalarAsync(ct);
                if (val != null && val != DBNull.Value) storeId = Convert.ToInt64(val);
            }

            var sku = string.IsNullOrWhiteSpace(request.Sku) ? $"MAN-{ownerUserId}-{DateTime.UtcNow:HHmmssfff}" : request.Sku.Trim();
            var status = request.ActivateImmediately ? "Active" : "Draft";
            var avail = request.ActivateImmediately ? request.OpeningStock : 0m;
            var pend = request.ActivateImmediately ? 0m : request.OpeningStock;

            long productId;
            await using (var ins = new MySqlCommand(
                "INSERT INTO `pos_retail_products` (`store_id`, `owner_user_id`, `source_type`, `sku`, `barcode`, `product_name`, `brand`, `category`, `unit`, `purchase_price`, `mrp`, `selling_price`, `gst_percentage`, `physical_stock`, `pending_pricing_stock`, `available_stock`, `min_stock`, `supplier_name`, `batch_number`, `expiry_date`, `image_url`, `status`) " +
                "VALUES (@sid, @uid, 'MANUAL', @sku, @bc, @name, @brand, @cat, @unit, @pp, @mrp, @sp, @gst, @qty, @pend, @avail, @min, @sup, @batch, @exp, @img, @status); SELECT LAST_INSERT_ID();", conn))
            {
                ins.Parameters.AddWithValue("@sid", storeId);
                ins.Parameters.AddWithValue("@uid", ownerUserId);
                ins.Parameters.AddWithValue("@sku", sku);
                ins.Parameters.AddWithValue("@bc", (object?)request.Barcode?.Trim() ?? DBNull.Value);
                ins.Parameters.AddWithValue("@name", request.ProductName.Trim());
                ins.Parameters.AddWithValue("@brand", (object?)request.Brand?.Trim() ?? DBNull.Value);
                ins.Parameters.AddWithValue("@cat", (object?)request.Category?.Trim() ?? DBNull.Value);
                ins.Parameters.AddWithValue("@unit", string.IsNullOrWhiteSpace(request.Unit) ? "Kg" : request.Unit.Trim());
                ins.Parameters.AddWithValue("@pp", request.PurchasePrice);
                ins.Parameters.AddWithValue("@mrp", request.Mrp > 0 ? request.Mrp : request.SellingPrice);
                ins.Parameters.AddWithValue("@sp", request.SellingPrice);
                ins.Parameters.AddWithValue("@gst", request.GstPercentage);
                ins.Parameters.AddWithValue("@qty", request.OpeningStock);
                ins.Parameters.AddWithValue("@pend", pend);
                ins.Parameters.AddWithValue("@avail", avail);
                ins.Parameters.AddWithValue("@min", request.MinStock);
                ins.Parameters.AddWithValue("@sup", (object?)request.SupplierName?.Trim() ?? DBNull.Value);
                ins.Parameters.AddWithValue("@batch", (object?)request.BatchNumber?.Trim() ?? DBNull.Value);
                ins.Parameters.AddWithValue("@exp", (object?)request.ExpiryDate ?? DBNull.Value);
                ins.Parameters.AddWithValue("@img", (object?)request.ImageUrl?.Trim() ?? DBNull.Value);
                ins.Parameters.AddWithValue("@status", status);
                productId = Convert.ToInt64(await ins.ExecuteScalarAsync(ct));
            }

            return new PosRetailProductDto
            {
                Id = productId,
                StoreId = storeId,
                SourceType = "MANUAL",
                Sku = sku,
                Barcode = request.Barcode?.Trim(),
                ProductName = request.ProductName.Trim(),
                Brand = request.Brand?.Trim(),
                Category = request.Category?.Trim(),
                Unit = string.IsNullOrWhiteSpace(request.Unit) ? "Kg" : request.Unit.Trim(),
                PurchasePrice = request.PurchasePrice,
                Mrp = request.Mrp > 0 ? request.Mrp : request.SellingPrice,
                SellingPrice = request.SellingPrice,
                GstPercentage = request.GstPercentage,
                PhysicalStock = request.OpeningStock,
                PendingPricingStock = pend,
                AvailableStock = avail,
                MinStock = request.MinStock,
                SupplierName = request.SupplierName?.Trim(),
                BatchNumber = request.BatchNumber?.Trim(),
                ExpiryDate = request.ExpiryDate,
                ImageUrl = request.ImageUrl?.Trim(),
                Status = status
            };
        }
    }
}
