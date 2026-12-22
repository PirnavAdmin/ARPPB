-- ============================================================================
-- VENDOR FRESH-DATABASE SCHEMA (reference) - DO NOT RUN ON THE EXISTING SHARED DATABASE.
-- Generated offline from the original (non-empty) form of VendorBaseline: creates all 22 Vendor-owned
-- tables + __VendorMigrationsHistory (+ its baseline row) for an EMPTY database that already has the shared
-- `Users` table. Tables are NOT created with IF NOT EXISTS: running this where they exist will fail/duplicate.
-- Stored procedures, triggers, views and the 11 raw-SQL-only vendor tables are NOT included; use the
-- scripts in DatabaseScripts/ (VendorOperationsSetup.sql, VendorPortalTables.sql, ...) for those.
-- ============================================================================
﻿CREATE TABLE IF NOT EXISTS `__VendorMigrationsHistory` (
    `MigrationId` varchar(150) CHARACTER SET utf8mb4 NOT NULL,
    `ProductVersion` varchar(32) CHARACTER SET utf8mb4 NOT NULL,
    CONSTRAINT `PK___VendorMigrationsHistory` PRIMARY KEY (`MigrationId`)
) CHARACTER SET=utf8mb4;

START TRANSACTION;

ALTER DATABASE CHARACTER SET utf8mb4;

CREATE TABLE `vendor_customers` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `VendorId` bigint NOT NULL DEFAULT 1,
    `CustomerCode` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `CustomerName` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `BusinessName` varchar(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `CustomerType` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Wholesaler',
    `MobileNumber` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Email` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `Address` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `District` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `State` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `PinCode` varchar(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `Gstin` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `CreditLimit` decimal(14,2) NOT NULL DEFAULT 0.00,
    `Status` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Active',
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `UpdatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6) ON UPDATE current_timestamp(6),
    `AccountHolderName` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `BankAccountNumber` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `BankName` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `BranchName` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `IfscCode` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `OpeningBalance` decimal(14,2) NOT NULL DEFAULT 0.00,
    `Pan` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    CONSTRAINT `PK_vendor_customers` PRIMARY KEY (`Id`)
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_farmers` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `VendorId` bigint NOT NULL DEFAULT 1,
    `FarmerCode` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `FullName` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `FatherOrSpouseName` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `MobileNumber` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Email` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `Village` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `District` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `State` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `PinCode` varchar(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `LandAcres` decimal(10,2) NOT NULL DEFAULT 0.00,
    `RegisteredCrops` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `BankAccountNumber` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `IfscCode` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `BankName` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `AadhaarNumber` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `Status` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Active',
    `RegisteredAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `UpdatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6) ON UPDATE current_timestamp(6),
    `AccountHolderName` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `Address` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `BranchName` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `Mandal` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    CONSTRAINT `PK_vendor_farmers` PRIMARY KEY (`Id`)
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_finished_products` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `VendorId` bigint NOT NULL DEFAULT 1,
    `ProductCode` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `ProductName` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Category` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `SourceRawMaterial` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `BrandName` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Packaging` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `AvailableQuantity` decimal(12,2) NOT NULL DEFAULT 0.00,
    `SoldQuantity` decimal(12,2) NOT NULL DEFAULT 0.00,
    `Unit` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Quintal',
    `MfgDate` datetime(6) NOT NULL,
    `ExpiryDate` datetime(6) NOT NULL,
    `ProductionCost` decimal(14,2) NOT NULL DEFAULT 0.00,
    `SellingPrice` decimal(14,2) NOT NULL DEFAULT 0.00,
    `ProfitMarginPercentage` decimal(6,2) NOT NULL DEFAULT 0.00,
    `MinThresholdQuantity` decimal(12,2) NOT NULL DEFAULT 10.00,
    `Status` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Active',
    `ImageUrl` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `UpdatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6) ON UPDATE current_timestamp(6),
    CONSTRAINT `PK_vendor_finished_products` PRIMARY KEY (`Id`)
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_middlemen` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `VendorId` bigint NOT NULL DEFAULT 1,
    `MiddlemanCode` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `FullName` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Email` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `MobileNumber` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `BusinessName` varchar(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Gstin` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `Pan` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `MarketYardLocation` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `District` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `State` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `PinCode` varchar(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `OpeningBalance` decimal(14,2) NOT NULL DEFAULT 0.00,
    `Status` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Active',
    `RegisteredAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `UpdatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6) ON UPDATE current_timestamp(6),
    `AccountHolderName` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `BankAccountNumber` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `BankName` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `BranchName` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `IfscCode` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    CONSTRAINT `PK_vendor_middlemen` PRIMARY KEY (`Id`)
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_processing_batches` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `VendorId` bigint NOT NULL DEFAULT 1,
    `ProcessingCode` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `BatchNumber` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `RawMaterialName` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `SourceStockId` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `InputQuantity` decimal(12,2) NOT NULL DEFAULT 0.00,
    `Unit` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Quintal',
    `WastageQuantity` decimal(12,2) NOT NULL DEFAULT 0.00,
    `WastagePercentage` decimal(6,2) NOT NULL DEFAULT 0.00,
    `ProcessingExpenses` decimal(14,2) NOT NULL DEFAULT 0.00,
    `TotalBatchCost` decimal(14,2) NOT NULL DEFAULT 0.00,
    `UnitCost` decimal(14,2) NOT NULL DEFAULT 0.00,
    `UnitCostLabel` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '₹/Quintal',
    `Status` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Completed',
    `ProcessingDate` datetime(6) NOT NULL,
    `Notes` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `UpdatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6) ON UPDATE current_timestamp(6),
    CONSTRAINT `PK_vendor_processing_batches` PRIMARY KEY (`Id`)
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_raw_material_stocks` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `VendorId` bigint NOT NULL DEFAULT 1,
    `StockCode` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `CropName` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `CropVariety` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `SupplierName` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `SupplierCategory` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Farmer',
    `PurchaseId` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `BatchNumber` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `PurchaseDate` datetime(6) NOT NULL,
    `PurchasedQuantity` decimal(12,2) NOT NULL DEFAULT 0.00,
    `ProcessedQuantity` decimal(12,2) NOT NULL DEFAULT 0.00,
    `AvailableQuantity` decimal(12,2) NOT NULL DEFAULT 0.00,
    `Unit` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Quintal',
    `AverageCost` decimal(14,2) NOT NULL DEFAULT 0.00,
    `QualityGrade` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Grade A (Standard FAQ)',
    `Status` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'In Stock',
    `MinThresholdQuantity` decimal(12,2) NOT NULL DEFAULT 15.00,
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `UpdatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6) ON UPDATE current_timestamp(6),
    CONSTRAINT `PK_vendor_raw_material_stocks` PRIMARY KEY (`Id`)
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `Vendors` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `UserId` bigint NOT NULL,
    `VendorCode` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `CreatedAt` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `UpdatedAt` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    CONSTRAINT `PK_Vendors` PRIMARY KEY (`Id`),
    CONSTRAINT `FK_Vendors_Users_UserId` FOREIGN KEY (`UserId`) REFERENCES `Users` (`Id`) ON DELETE CASCADE
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_uca1400_ai_ci;

CREATE TABLE `vp_otp_confirmations` (
    `id` bigint NOT NULL AUTO_INCREMENT,
    `vendor_id` bigint NOT NULL,
    `confirmation_code` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `transaction_code` varchar(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `party_category` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `party_name` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `party_code` varchar(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `mobile` varchar(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `transaction_type` varchar(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `product` varchar(250) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `quantity` decimal(18,3) NOT NULL DEFAULT 0.000,
    `unit` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `amount` decimal(18,2) NOT NULL DEFAULT 0.00,
    `otp_hash` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `otp_status` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Sent',
    `attempts` int NOT NULL DEFAULT 0,
    `sent_at` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `expires_at` datetime(6) NOT NULL,
    `confirmed_at` datetime(6) NULL,
    `sale_id` bigint NULL,
    `created_at` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `updated_at` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    CONSTRAINT `PK_vp_otp_confirmations` PRIMARY KEY (`id`)
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vp_sales` (
    `id` bigint NOT NULL AUTO_INCREMENT,
    `vendor_id` bigint NOT NULL,
    `middleman_id` bigint NULL,
    `sale_code` varchar(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `order_code` varchar(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `customer_user_id` bigint NOT NULL,
    `customer_code` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `customer_name` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `business_name` varchar(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `customer_mobile` varchar(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `customer_email` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `customer_district` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `customer_state` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `delivery_address` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `items_subtotal` decimal(18,2) NOT NULL DEFAULT 0.00,
    `discount_amount` decimal(18,2) NOT NULL DEFAULT 0.00,
    `tax_amount` decimal(18,2) NOT NULL DEFAULT 0.00,
    `delivery_charges` decimal(18,2) NOT NULL DEFAULT 0.00,
    `other_charges` decimal(18,2) NOT NULL DEFAULT 0.00,
    `total_amount` decimal(18,2) NOT NULL DEFAULT 0.00,
    `amount_received` decimal(18,2) NOT NULL DEFAULT 0.00,
    `sale_date` date NOT NULL,
    `expected_delivery_date` date NULL,
    `expected_payment_date` date NULL,
    `payment_terms` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `notes` varchar(1000) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `otp_status` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'NotSent',
    `payment_status` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Unpaid',
    `order_status` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Draft',
    `cancel_reason` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `delivered_at` datetime(6) NULL,
    `created_at` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `updated_at` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `customer_gstin` varchar(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    CONSTRAINT `PK_vp_sales` PRIMARY KEY (`id`)
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_customer_orders` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `CustomerId` bigint NOT NULL,
    `OrderCode` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `ProductName` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Quantity` decimal(12,2) NOT NULL DEFAULT 0.00,
    `Unit` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Quintal',
    `TotalAmount` decimal(14,2) NOT NULL DEFAULT 0.00,
    `DueAmount` decimal(14,2) NOT NULL DEFAULT 0.00,
    `OrderStatus` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Completed',
    `OrderDate` datetime(6) NOT NULL,
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    CONSTRAINT `PK_vendor_customer_orders` PRIMARY KEY (`Id`),
    CONSTRAINT `FK_vendor_customer_orders_cust` FOREIGN KEY (`CustomerId`) REFERENCES `vendor_customers` (`Id`) ON DELETE CASCADE
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_farmer_otp_logs` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `FarmerId` bigint NOT NULL,
    `OtpCode` varchar(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Purpose` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `ActionDetails` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Status` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Verified',
    `VerifiedAt` datetime(6) NULL,
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    CONSTRAINT `PK_vendor_farmer_otp_logs` PRIMARY KEY (`Id`),
    CONSTRAINT `FK_vendor_farmer_otp_logs_farmer` FOREIGN KEY (`FarmerId`) REFERENCES `vendor_farmers` (`Id`) ON DELETE CASCADE
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_farmer_payments` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `FarmerId` bigint NOT NULL,
    `PaymentCode` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `VoucherNumber` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Amount` decimal(14,2) NOT NULL DEFAULT 0.00,
    `PaymentMethod` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Bank Transfer',
    `PaymentDate` datetime(6) NOT NULL,
    `ReferenceNumber` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `Status` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Completed',
    `Notes` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    CONSTRAINT `PK_vendor_farmer_payments` PRIMARY KEY (`Id`),
    CONSTRAINT `FK_vendor_farmer_payments_farmer` FOREIGN KEY (`FarmerId`) REFERENCES `vendor_farmers` (`Id`) ON DELETE CASCADE
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_farmer_purchases` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `FarmerId` bigint NOT NULL,
    `PurchaseCode` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `BillNumber` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `CropName` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `CropVariety` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Quantity` decimal(12,2) NOT NULL DEFAULT 0.00,
    `Unit` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Quintal',
    `RatePerUnit` decimal(12,2) NOT NULL DEFAULT 0.00,
    `TotalAmount` decimal(14,2) NOT NULL DEFAULT 0.00,
    `DueAmount` decimal(14,2) NOT NULL DEFAULT 0.00,
    `PaymentStatus` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Pending',
    `PurchaseDate` datetime(6) NOT NULL,
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `DecisionAt` datetime(6) NULL,
    `OrderStatus` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Accepted',
    `RejectionReason` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    CONSTRAINT `PK_vendor_farmer_purchases` PRIMARY KEY (`Id`),
    CONSTRAINT `FK_vendor_farmer_purchases_farmer` FOREIGN KEY (`FarmerId`) REFERENCES `vendor_farmers` (`Id`) ON DELETE CASCADE
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_finished_product_movements` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `FinishedProductId` bigint NOT NULL,
    `MovementCode` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `MovementType` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `ReferenceId` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `QuantityChange` decimal(12,2) NOT NULL DEFAULT 0.00,
    `Unit` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Quintal',
    `BalanceAfter` decimal(12,2) NOT NULL DEFAULT 0.00,
    `MovementDate` datetime(6) NOT NULL,
    `Remarks` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    CONSTRAINT `PK_vendor_finished_product_movements` PRIMARY KEY (`Id`),
    CONSTRAINT `FK_vendor_fin_prod_movements` FOREIGN KEY (`FinishedProductId`) REFERENCES `vendor_finished_products` (`Id`) ON DELETE CASCADE
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_middleman_otp_logs` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `MiddlemanId` bigint NOT NULL,
    `OtpCode` varchar(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Purpose` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `ActionDetails` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Status` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Verified',
    `VerifiedAt` datetime(6) NULL,
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    CONSTRAINT `PK_vendor_middleman_otp_logs` PRIMARY KEY (`Id`),
    CONSTRAINT `FK_vendor_middleman_otp_logs_mid` FOREIGN KEY (`MiddlemanId`) REFERENCES `vendor_middlemen` (`Id`) ON DELETE CASCADE
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_middleman_payments` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `MiddlemanId` bigint NOT NULL,
    `PaymentCode` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `VoucherNumber` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Amount` decimal(14,2) NOT NULL DEFAULT 0.00,
    `PaymentMethod` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'RTGS/NEFT',
    `PaymentDate` datetime(6) NOT NULL,
    `ReferenceNumber` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `Status` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Completed',
    `Notes` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    CONSTRAINT `PK_vendor_middleman_payments` PRIMARY KEY (`Id`),
    CONSTRAINT `FK_vendor_middleman_payments_mid` FOREIGN KEY (`MiddlemanId`) REFERENCES `vendor_middlemen` (`Id`) ON DELETE CASCADE
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_middleman_purchases` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `MiddlemanId` bigint NOT NULL,
    `PurchaseCode` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `BillNumber` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `CropName` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `CropVariety` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `Quantity` decimal(12,2) NOT NULL DEFAULT 0.00,
    `Unit` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Quintal',
    `RatePerUnit` decimal(12,2) NOT NULL DEFAULT 0.00,
    `TotalAmount` decimal(14,2) NOT NULL DEFAULT 0.00,
    `DueAmount` decimal(14,2) NOT NULL DEFAULT 0.00,
    `PaymentStatus` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Pending',
    `PurchaseDate` datetime(6) NOT NULL,
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    `DecisionAt` datetime(6) NULL,
    `DecisionByUserId` bigint NULL,
    `OrderStatus` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Pending',
    `RejectionReason` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    CONSTRAINT `PK_vendor_middleman_purchases` PRIMARY KEY (`Id`),
    CONSTRAINT `FK_vendor_middleman_purchases_mid` FOREIGN KEY (`MiddlemanId`) REFERENCES `vendor_middlemen` (`Id`) ON DELETE CASCADE
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_processing_outputs` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `ProcessingBatchId` bigint NOT NULL,
    `OutputProductName` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `OutputQuantity` decimal(12,2) NOT NULL DEFAULT 0.00,
    `Unit` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Quintal',
    `OutputType` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Main Product',
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    CONSTRAINT `PK_vendor_processing_outputs` PRIMARY KEY (`Id`),
    CONSTRAINT `FK_vendor_proc_outputs_batch` FOREIGN KEY (`ProcessingBatchId`) REFERENCES `vendor_processing_batches` (`Id`) ON DELETE CASCADE
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_stock_movements` (
    `Id` bigint NOT NULL AUTO_INCREMENT,
    `StockId` bigint NOT NULL,
    `MovementCode` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `MovementDate` datetime(6) NOT NULL,
    `BatchNumber` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `CropName` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `MovementType` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `ReferenceId` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `QuantityChange` decimal(12,2) NOT NULL DEFAULT 0.00,
    `Unit` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT 'Quintal',
    `BalanceAfter` decimal(12,2) NOT NULL DEFAULT 0.00,
    `Remarks` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
    `CreatedAt` datetime(6) NOT NULL DEFAULT current_timestamp(6),
    CONSTRAINT `PK_vendor_stock_movements` PRIMARY KEY (`Id`),
    CONSTRAINT `FK_vendor_stock_movements_stock` FOREIGN KEY (`StockId`) REFERENCES `vendor_raw_material_stocks` (`Id`) ON DELETE CASCADE
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_profiles` (
    `id` bigint NOT NULL AUTO_INCREMENT,
    `vendor_id` bigint NULL,
    `vendor_code` varchar(30) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `business_name` varchar(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `owner_name` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `mobile` varchar(10) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `email` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `gstin` varchar(15) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NULL,
    `business_reg_number` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `ApmcLicenseNumber` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NULL,
    `business_type` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `business_address` varchar(500) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `district` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `state` varchar(100) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `pin_code` varchar(6) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `Latitude` decimal(10,7) NULL,
    `Longitude` decimal(10,7) NULL,
    `is_active` tinyint(1) NOT NULL DEFAULT TRUE,
    `is_verified` tinyint(1) NOT NULL DEFAULT FALSE,
    `otp_security_enabled` tinyint(1) NOT NULL DEFAULT TRUE,
    `gst_billing_enabled` tinyint(1) NOT NULL DEFAULT TRUE,
    `compliance_updated_at` datetime(6) NULL,
    `created_at` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    `logo_content_type` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NULL,
    `logo_data` mediumblob NULL,
    `logo_file_name` varchar(255) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NULL,
    CONSTRAINT `PK_vendor_profiles` PRIMARY KEY (`id`),
    CONSTRAINT `FK_vendor_profiles_Vendors` FOREIGN KEY (`vendor_id`) REFERENCES `Vendors` (`Id`) ON DELETE SET NULL
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_uca1400_ai_ci;

CREATE TABLE `vp_sale_items` (
    `id` bigint NOT NULL AUTO_INCREMENT,
    `sale_id` bigint NOT NULL,
    `finished_batch_id` bigint NOT NULL,
    `product_name` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `batch_code` varchar(40) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `processing_batch_ref` varchar(50) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NULL,
    `quantity` decimal(18,3) NOT NULL,
    `unit` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL,
    `price_per_unit` decimal(18,2) NOT NULL,
    `cost_per_unit` decimal(18,2) NOT NULL DEFAULT 0.00,
    `line_total` decimal(18,2) NOT NULL,
    CONSTRAINT `PK_vp_sale_items` PRIMARY KEY (`id`),
    CONSTRAINT `FK_vp_sale_items_sale` FOREIGN KEY (`sale_id`) REFERENCES `vp_sales` (`id`) ON DELETE CASCADE
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE `vendor_bank_accounts` (
    `id` bigint NOT NULL AUTO_INCREMENT,
    `vendor_profile_id` bigint NOT NULL,
    `account_holder_name` varchar(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `bank_name` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `branch_name` varchar(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `account_number` varchar(20) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `ifsc_code` varchar(11) CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci NOT NULL,
    `is_primary` tinyint(1) NOT NULL DEFAULT TRUE,
    `created_at` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6),
    `updated_at` datetime(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6) ON UPDATE CURRENT_TIMESTAMP(6),
    CONSTRAINT `PK_vendor_bank_accounts` PRIMARY KEY (`id`),
    CONSTRAINT `FK_vendor_bank_accounts_profile` FOREIGN KEY (`vendor_profile_id`) REFERENCES `vendor_profiles` (`id`) ON DELETE CASCADE
) CHARACTER SET=utf8mb4 COLLATE=utf8mb4_uca1400_ai_ci;

CREATE INDEX `IX_vendor_bank_accounts_profile` ON `vendor_bank_accounts` (`vendor_profile_id`);

CREATE INDEX `IX_vendor_customer_orders_cust` ON `vendor_customer_orders` (`CustomerId`);

CREATE INDEX `IX_vendor_customers_mobile` ON `vendor_customers` (`MobileNumber`);

CREATE INDEX `IX_vendor_customers_status` ON `vendor_customers` (`VendorId`, `Status`);

CREATE UNIQUE INDEX `UQ_vendor_customers_code` ON `vendor_customers` (`VendorId`, `CustomerCode`);

CREATE INDEX `IX_vendor_farmer_otp_logs_farmer` ON `vendor_farmer_otp_logs` (`FarmerId`);

CREATE INDEX `IX_vendor_farmer_payments_farmer` ON `vendor_farmer_payments` (`FarmerId`);

CREATE INDEX `IX_vendor_farmer_purchases_farmer` ON `vendor_farmer_purchases` (`FarmerId`);

CREATE INDEX `IX_vendor_farmers_mobile` ON `vendor_farmers` (`MobileNumber`);

CREATE INDEX `IX_vendor_farmers_status` ON `vendor_farmers` (`VendorId`, `Status`);

CREATE UNIQUE INDEX `UQ_vendor_farmers_code` ON `vendor_farmers` (`VendorId`, `FarmerCode`);

CREATE INDEX `IX_vendor_fin_prod_movements` ON `vendor_finished_product_movements` (`FinishedProductId`);

CREATE INDEX `IX_vendor_finished_product_cat` ON `vendor_finished_products` (`Category`);

CREATE INDEX `IX_vendor_finished_product_status` ON `vendor_finished_products` (`VendorId`, `Status`);

CREATE UNIQUE INDEX `UQ_vendor_finished_product_code` ON `vendor_finished_products` (`VendorId`, `ProductCode`);

CREATE INDEX `IX_vendor_middleman_otp_logs_mid` ON `vendor_middleman_otp_logs` (`MiddlemanId`);

CREATE INDEX `IX_vendor_middleman_payments_mid` ON `vendor_middleman_payments` (`MiddlemanId`);

CREATE INDEX `IX_vendor_middleman_purchases_mid` ON `vendor_middleman_purchases` (`MiddlemanId`);

CREATE INDEX `ix_vmp_mid_date` ON `vendor_middleman_purchases` (`MiddlemanId`, `PurchaseDate`);

CREATE INDEX `ix_vmp_mid_status_date` ON `vendor_middleman_purchases` (`MiddlemanId`, `OrderStatus`, `PurchaseDate`);

CREATE INDEX `IX_vendor_middlemen_mobile` ON `vendor_middlemen` (`MobileNumber`);

CREATE INDEX `IX_vendor_middlemen_status` ON `vendor_middlemen` (`VendorId`, `Status`);

CREATE UNIQUE INDEX `UQ_vendor_middlemen_code` ON `vendor_middlemen` (`VendorId`, `MiddlemanCode`);

CREATE INDEX `IX_vendor_processing_status` ON `vendor_processing_batches` (`VendorId`, `Status`);

CREATE UNIQUE INDEX `UQ_vendor_processing_code` ON `vendor_processing_batches` (`VendorId`, `ProcessingCode`);

CREATE INDEX `IX_vendor_proc_outputs_batch` ON `vendor_processing_outputs` (`ProcessingBatchId`);

CREATE INDEX `IX_vendor_profiles_vendor_id` ON `vendor_profiles` (`vendor_id`);

CREATE UNIQUE INDEX `UX_vendor_profiles_code` ON `vendor_profiles` (`vendor_code`);

CREATE UNIQUE INDEX `UX_vendor_profiles_gstin` ON `vendor_profiles` (`gstin`);

CREATE INDEX `IX_vendor_raw_material_batch` ON `vendor_raw_material_stocks` (`BatchNumber`);

CREATE INDEX `IX_vendor_raw_material_status` ON `vendor_raw_material_stocks` (`VendorId`, `Status`);

CREATE UNIQUE INDEX `UQ_vendor_raw_material_code` ON `vendor_raw_material_stocks` (`VendorId`, `StockCode`);

CREATE INDEX `IX_vendor_stock_movements_stock` ON `vendor_stock_movements` (`StockId`);

CREATE UNIQUE INDEX `IX_Vendors_UserId` ON `Vendors` (`UserId`);

CREATE UNIQUE INDEX `IX_Vendors_VendorCode` ON `Vendors` (`VendorCode`);

CREATE INDEX `ix_vp_otpc_party_cat_txn` ON `vp_otp_confirmations` (`party_category`, `transaction_code`);

CREATE INDEX `IX_vp_otpc_sale` ON `vp_otp_confirmations` (`sale_id`);

CREATE INDEX `IX_vp_otpc_vendor_category` ON `vp_otp_confirmations` (`vendor_id`, `party_category`);

CREATE INDEX `IX_vp_sale_items_sale` ON `vp_sale_items` (`sale_id`);

CREATE INDEX `ix_vp_sales_mid_status_date` ON `vp_sales` (`middleman_id`, `order_status`, `sale_date`);

CREATE INDEX `IX_vp_sales_vendor_customer` ON `vp_sales` (`vendor_id`, `customer_user_id`);

CREATE INDEX `IX_vp_sales_vendor_status` ON `vp_sales` (`vendor_id`, `order_status`);

CREATE UNIQUE INDEX `UQ_vp_sales_order_code` ON `vp_sales` (`order_code`);

CREATE UNIQUE INDEX `UQ_vp_sales_sale_code` ON `vp_sales` (`sale_code`);

INSERT INTO `__VendorMigrationsHistory` (`MigrationId`, `ProductVersion`)
VALUES ('20261222092959_VendorBaseline', '8.0.11');

COMMIT;

