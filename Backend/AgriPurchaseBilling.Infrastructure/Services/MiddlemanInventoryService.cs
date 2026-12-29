using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Data;
using System.Linq;
using System.Threading.Tasks;
using AgriPurchaseBilling.Application.DTOs;
using AgriPurchaseBilling.Application.Interfaces;
using AgriPurchaseBilling.Domain.Entities;
using AgriPurchaseBilling.Infrastructure.Data;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Infrastructure;

namespace AgriPurchaseBilling.Infrastructure.Services
{
    public class MiddlemanInventoryService : IMiddlemanInventoryService
    {
        private readonly AppDbContext _context;

        public MiddlemanInventoryService(AppDbContext context)
        {
            _context = context;
        }

        public async Task<MiddlemanInventorySummaryDto> GetSummaryAsync(long middlemanId)
        {
            await SyncConfirmedPurchasesToInventoryAsync(middlemanId);

            var batches = await MiddlemanSpHelper.ExecuteSpReaderAsync(
                _context,
                "sp_MiddlemanGetInventoryBatches",
                async reader =>
                {
                    var items = new List<MiddlemanInventory>();
                    while (await reader.ReadAsync())
                    {
                        items.Add(ReadInventoryRow(reader));
                    }
                    return items;
                },
                ("p_middleman_id", middlemanId),
                ("p_search", null),
                ("p_crop", "ALL"),
                ("p_quality", "ALL"),
                ("p_status", "ALL"),
                ("p_offset", 0),
                ("p_limit", 10000));

            var totalPurchased = batches.Sum(x => x.PurchasedQuantity);
            var totalSold = batches.Sum(x => x.SoldQuantity);
            var totalAvail = batches.Sum(x => x.AvailableQuantity);
            var lowStockCount = batches.Count(x => string.Equals(x.Status, "Low Stock", StringComparison.OrdinalIgnoreCase) || x.AvailableQuantity <= x.MinimumThreshold);

            var batchDtos = batches.Select(MapToDto).ToList();

            return new MiddlemanInventorySummaryDto
            {
                MiddlemanId = middlemanId,
                TotalPurchasedStock = totalPurchased,
                TotalSoldStock = totalSold,
                AvailableStock = totalAvail,
                LowStockBatches = lowStockCount,
                TotalBatches = batches.Count,
                Batches = batchDtos
            };
        }

        public async Task<MiddlemanInventoryBatchDto?> GetBatchByIdAsync(long middlemanId, string idOrCode)
        {
            await SyncConfirmedPurchasesToInventoryAsync(middlemanId);

            var batch = await MiddlemanSpHelper.ExecuteSpReaderAsync(
                _context,
                "sp_MiddlemanGetInventoryBatchById",
                async reader => await reader.ReadAsync() ? ReadInventoryRow(reader) : null,
                ("p_middleman_id", middlemanId),
                ("p_batch_id", idOrCode?.Trim() ?? string.Empty));

            return batch != null ? MapToDto(batch) : null;
        }

        public async Task<decimal> GetAvailableStockForSaleAsync(long middlemanId, string cropName, string? variety, string? unit)
        {
            await SyncConfirmedPurchasesToInventoryAsync(middlemanId, forceSync: true);

            var connection = _context.Database.GetDbConnection();
            var shouldCloseConnection = connection.State != ConnectionState.Open;
            if (shouldCloseConnection)
            {
                await connection.OpenAsync();
            }

            try
            {
                await using var command = connection.CreateCommand();
                command.CommandType = CommandType.StoredProcedure;
                command.CommandText = "sp_MiddlemanGetAvailableStockForSale";

                AddParameter(command, "p_middleman_id", middlemanId);
                AddParameter(command, "p_crop_name", cropName);
                AddParameter(command, "p_variety", variety ?? "Standard");
                AddParameter(command, "p_unit", unit ?? "Quintal");

                var result = await command.ExecuteScalarAsync();
                return result == null || result == DBNull.Value ? 0m : Convert.ToDecimal(result);
            }
            finally
            {
                if (shouldCloseConnection)
                {
                    await connection.CloseAsync();
                }
            }
        }

        private static readonly ConcurrentDictionary<long, DateTime> LastSyncUtcByMiddleman = new();
        private static readonly TimeSpan SyncCooldown = TimeSpan.FromSeconds(60);

        private async Task SyncConfirmedPurchasesToInventoryAsync(long middlemanId, bool forceSync = false)
        {
            var now = DateTime.UtcNow;
            if (!forceSync &&
                LastSyncUtcByMiddleman.TryGetValue(middlemanId, out var lastSync) &&
                now - lastSync < SyncCooldown)
            {
                return;
            }

            try
            {
                await _context.Database.ExecuteSqlInterpolatedAsync(
                    $"CALL sp_MiddlemanSyncConfirmedPurchasesToInventory({middlemanId})");
                LastSyncUtcByMiddleman[middlemanId] = now;
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine($"[MiddlemanInventoryService] SyncConfirmedPurchasesToInventoryAsync failed for middleman {middlemanId}: {ex.Message}");
            }
        }

        private static void AddParameter(System.Data.Common.DbCommand command, string name, object value)
        {
            var parameter = command.CreateParameter();
            parameter.ParameterName = name;
            parameter.Value = value;
            command.Parameters.Add(parameter);
        }

        public async Task<MiddlemanInventoryBatchDto> CreateBatchAsync(long middlemanId, CreateInventoryBatchRequest request)
        {
            var entity = await MiddlemanSpHelper.ExecuteSpReaderAsync(
                _context,
                "sp_MiddlemanCreateInventoryBatch",
                async reader => await reader.ReadAsync() ? ReadInventoryRow(reader) : null,
                ("p_middleman_id", middlemanId),
                ("p_crop_name", request.CropName),
                ("p_crop_variety", request.Variety),
                ("p_supplier_id", request.FarmerId),
                ("p_supplier_name", request.FarmerName),
                ("p_purchase_id", request.PurchaseId),
                ("p_purchase_date", request.PurchaseDate ?? DateTime.UtcNow),
                ("p_purchased_quantity", request.PurchasedQuantity),
                ("p_purchase_rate", request.PurchaseRate),
                ("p_allocated_charges", request.AllocatedCharges),
                ("p_unit", request.Unit),
                ("p_quality_grade", request.Quality),
                ("p_storage_location", request.GodownLocation),
                ("p_minimum_threshold", request.MinimumThreshold > 0 ? request.MinimumThreshold : 10m));

            return MapToDto(entity ?? throw new InvalidOperationException("Failed to create inventory batch."));
        }

        public async Task<MiddlemanInventoryBatchDto?> UpdateBatchAsync(long middlemanId, long id, UpdateInventoryBatchRequest request)
        {
            var entity = await MiddlemanSpHelper.ExecuteSpReaderAsync(
                _context,
                "sp_MiddlemanUpdateInventoryBatch",
                async reader => await reader.ReadAsync() ? ReadInventoryRow(reader) : null,
                ("p_middleman_id", middlemanId),
                ("p_id", id),
                ("p_available_quantity", request.AvailableQuantity),
                ("p_sold_quantity", request.SoldQuantity),
                ("p_storage_location", string.IsNullOrWhiteSpace(request.GodownLocation) ? null : request.GodownLocation.Trim()),
                ("p_minimum_threshold", request.MinimumThreshold),
                ("p_status", string.IsNullOrWhiteSpace(request.Status) ? null : request.Status.Trim()));

            return entity == null ? null : MapToDto(entity);
        }

        public async Task<bool> DeleteBatchAsync(long middlemanId, string idOrCode)
        {
            await MiddlemanSpHelper.ExecuteSpNonQueryAsync(
                _context,
                "sp_Middleman_DeleteInventoryBatch",
                ("p_middleman_id", middlemanId),
                ("p_batch_id", idOrCode?.Trim() ?? string.Empty));
            return true;
        }

        private static MiddlemanInventory ReadInventoryRow(System.Data.Common.DbDataReader r)
        {
            string? OptStr(string col)
            {
                var i = r.GetOrdinal(col);
                return r.IsDBNull(i) ? null : r.GetString(i);
            }

            return new MiddlemanInventory
            {
                Id = r.GetInt64(r.GetOrdinal("Id")),
                MiddlemanId = r.GetInt64(r.GetOrdinal("MiddlemanId")),
                StockCode = OptStr("StockCode") ?? string.Empty,
                CropName = OptStr("CropName") ?? string.Empty,
                CropVariety = OptStr("CropVariety"),
                SupplierId = OptStr("SupplierId"),
                SupplierName = OptStr("SupplierName"),
                SupplierCategory = OptStr("SupplierCategory") ?? "Farmer",
                PurchaseId = OptStr("PurchaseId"),
                BatchNumber = OptStr("BatchNumber") ?? string.Empty,
                PurchaseDate = r.GetDateTime(r.GetOrdinal("PurchaseDate")),
                PurchasedQuantity = r.GetDecimal(r.GetOrdinal("PurchasedQuantity")),
                ProcessedQuantity = r.GetDecimal(r.GetOrdinal("ProcessedQuantity")),
                SoldQuantity = r.GetDecimal(r.GetOrdinal("SoldQuantity")),
                AvailableQuantity = r.GetDecimal(r.GetOrdinal("AvailableQuantity")),
                MinimumThreshold = r.GetDecimal(r.GetOrdinal("MinimumThreshold")),
                Unit = OptStr("Unit") ?? "Quintal",
                PurchaseRate = r.GetDecimal(r.GetOrdinal("PurchaseRate")),
                AllocatedCharges = r.GetDecimal(r.GetOrdinal("AllocatedCharges")),
                AverageCost = r.GetDecimal(r.GetOrdinal("AverageCost")),
                TotalPurchaseCost = r.GetDecimal(r.GetOrdinal("TotalPurchaseCost")),
                QualityGrade = OptStr("QualityGrade"),
                StorageLocation = OptStr("StorageLocation"),
                Status = OptStr("Status") ?? "In Stock",
                CreatedAt = r.GetDateTime(r.GetOrdinal("CreatedAt")),
                UpdatedAt = r.GetDateTime(r.GetOrdinal("UpdatedAt"))
            };
        }

        private static MiddlemanInventoryBatchDto MapToDto(MiddlemanInventory x)
        {
            return new MiddlemanInventoryBatchDto
            {
                Id = x.Id,
                MiddlemanId = x.MiddlemanId,
                StockId = x.StockCode,
                CropName = x.CropName,
                Variety = x.CropVariety ?? "Standard",
                FarmerId = x.SupplierId ?? string.Empty,
                FarmerName = x.SupplierName ?? string.Empty,
                SupplierCategory = x.SupplierCategory ?? "Farmer",
                PurchaseId = x.PurchaseId ?? string.Empty,
                BatchNumber = x.BatchNumber,
                PurchaseDate = x.PurchaseDate,
                PurchasedQuantity = x.PurchasedQuantity,
                ProcessedQuantity = x.ProcessedQuantity,
                SoldQuantity = x.SoldQuantity,
                AvailableQuantity = x.AvailableQuantity,
                MinimumThreshold = x.MinimumThreshold,
                Unit = x.Unit,
                PurchaseRate = x.PurchaseRate > 0 ? x.PurchaseRate : (x.PurchasedQuantity > 0 ? Math.Round(x.TotalPurchaseCost / x.PurchasedQuantity, 2) : 0),
                AllocatedCharges = x.AllocatedCharges,
                AverageCost = x.AverageCost,
                TotalPurchaseCost = x.TotalPurchaseCost,
                Quality = x.QualityGrade ?? "Grade A",
                GodownLocation = x.StorageLocation ?? "Main Godown",
                Status = x.Status,
                CreatedAt = x.CreatedAt,
                UpdatedAt = x.UpdatedAt
            };
        }
    }
}
