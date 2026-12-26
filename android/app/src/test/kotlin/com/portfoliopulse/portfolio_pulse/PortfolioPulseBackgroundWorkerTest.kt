package com.portfoliopulse.portfolio_pulse

import androidx.work.NetworkType
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.IOException
import java.util.Calendar
import java.util.TimeZone

class PortfolioPulseBackgroundWorkerTest {

    private fun utcDay(year: Int, month1Based: Int, day: Int): Calendar =
        Calendar.getInstance(TimeZone.getTimeZone("UTC")).apply {
            set(year, month1Based - 1, day, 12, 30, 0)
            set(Calendar.MILLISECOND, 0)
        }

    @Test
    fun resolveYahooCurrencyScale_handlesMinorAndMajorCurrencies() {
        assertEquals(1.0, PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale("EUR", "EUR")!!, 1e-9)
        assertEquals(1.0, PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale("usd", "USD")!!, 1e-9)
        assertEquals(0.01, PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale("GBp", "GBP")!!, 1e-9)
        assertEquals(0.01, PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale("GBX", "GBP")!!, 1e-9)
        assertEquals(0.01, PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale("ZAc", "ZAR")!!, 1e-9)
        assertEquals(0.01, PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale("ILA", "ILS")!!, 1e-9)
        assertEquals(0.01, PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale("USc", "USD")!!, 1e-9)
        assertEquals(0.01, PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale("EUc", "EUR")!!, 1e-9)
        assertEquals(100.0, PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale("GBP", "GBp")!!, 1e-9)
        assertEquals(1.0, PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale("GBp", "GBX")!!, 1e-9)
        assertEquals(1.0, PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale(null, "EUR")!!, 1e-9)
        assertEquals(1.0, PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale("", "EUR")!!, 1e-9)

        assertNull(PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale("USD", "EUR"))
        assertNull(PortfolioPulseBackgroundWorker.resolveYahooCurrencyScale("GBp", "EUR"))
    }

    @Test
    fun computeDueDcaDateOnOrBeforeToday_handlesMonthlyQuarterlyTrueMonthEndAndOfflineCatchup() {
        // Monthly plan starting 2025-01-15: due on 2026-06-15, not on 2026-06-14 (30 days after May 15)
        assertEquals(
            "2026-06-15",
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-15",
                intervalMonths = 1,
                today = utcDay(2026, 6, 15)
            )
        )
        assertNull(
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-15",
                intervalMonths = 1,
                today = utcDay(2026, 6, 14)
            )
        )

        // Offline catch-up: device offline on 2026-06-15 wakes up on 2026-06-18 -> still catches 2026-06-15!
        assertEquals(
            "2026-06-15",
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-15",
                intervalMonths = 1,
                today = utcDay(2026, 6, 18)
            )
        )
        // Beyond 14-day lookback window -> returns null
        assertNull(
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-15",
                intervalMonths = 1,
                today = utcDay(2026, 6, 30)
            )
        )

        // Quarterly plan starting 2025-01-10: due in Apr/Jul/Oct, catches up on Apr 12, NOT in Mar
        assertEquals(
            "2026-04-10",
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-10",
                intervalMonths = 3,
                today = utcDay(2026, 4, 10)
            )
        )
        assertEquals(
            "2026-04-10",
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-10",
                intervalMonths = 3,
                today = utcDay(2026, 4, 12)
            )
        )
        assertNull(
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-10",
                intervalMonths = 3,
                today = utcDay(2026, 3, 10)
            )
        )

        // Day 31 clamps to each month's TRUE last day (NOT coerced to 28th!):
        // Feb non-leap -> 28, Feb leap -> 29, Mar -> 31 (NOT 28), Apr -> 30 (NOT 28)
        assertEquals(
            "2026-02-28",
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-31",
                intervalMonths = 1,
                today = utcDay(2026, 2, 28)
            )
        )
        assertEquals(
            "2028-02-29",
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-31",
                intervalMonths = 1,
                today = utcDay(2028, 2, 29)
            )
        )
        assertNull(
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-31",
                intervalMonths = 1,
                today = utcDay(2026, 3, 28)
            )
        )
        assertEquals(
            "2026-03-31",
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-31",
                intervalMonths = 1,
                today = utcDay(2026, 3, 31)
            )
        )
        assertEquals(
            "2026-04-30",
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-31",
                intervalMonths = 1,
                today = utcDay(2026, 4, 30)
            )
        )

        // Future start date and invalid dates return null
        assertNull(
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2027-01-01",
                intervalMonths = 1,
                today = utcDay(2026, 6, 15)
            )
        )
        assertNull(
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "bad-date",
                intervalMonths = 1,
                today = utcDay(2026, 6, 15)
            )
        )
    }

    @Test
    fun workConstraints_dcaRunsOfflineWithoutBatteryGateWhilePriceAlertsRequireNetwork() {
        val dca = PortfolioPulseBackgroundWorker.buildDcaWorkConstraints()
        assertEquals(NetworkType.NOT_REQUIRED, dca.requiredNetworkType)
        assertFalse(dca.requiresBatteryNotLow())

        val alerts = PortfolioPulseBackgroundWorker.buildPriceAlertWorkConstraints()
        assertEquals(NetworkType.CONNECTED, alerts.requiredNetworkType)
        assertTrue(alerts.requiresBatteryNotLow())
    }

    @Test
    fun readBoundedText_enforcesHardByteCapToPreventOomDoS() {
        val okPayload = "a".repeat(128).toByteArray(Charsets.UTF_8)
        assertEquals(
            128,
            PortfolioPulseBackgroundWorker.readBoundedText(ByteArrayInputStream(okPayload), maxBytes = 128).length
        )

        val oversized = ByteArray(129) { 'x'.code.toByte() }
        try {
            PortfolioPulseBackgroundWorker.readBoundedText(ByteArrayInputStream(oversized), maxBytes = 128)
            fail("Expected ResponseTooLargeException")
        } catch (_: ResponseTooLargeException) {
            // Expected
        }
    }

    @Test
    fun stableNotificationId_isDeterministicPositiveAndAvoidsIndexCollisions() {
        val idA = PortfolioPulseBackgroundWorker.stableNotificationId("price_alert", "alert-1|100")
        val idB = PortfolioPulseBackgroundWorker.stableNotificationId("price_alert", "alert-2|100")
        val idA2 = PortfolioPulseBackgroundWorker.stableNotificationId("price_alert", "alert-1|101")
        val idDca1 = PortfolioPulseBackgroundWorker.stableNotificationId("dca_reminder", "plan-pea|2026-06-15")
        val idDca2 = PortfolioPulseBackgroundWorker.stableNotificationId("dca_reminder", "plan-pea|2026-07-15")

        assertEquals(idA, PortfolioPulseBackgroundWorker.stableNotificationId("price_alert", "alert-1|100"))
        assertTrue(idA >= 10_000)
        assertTrue(idB >= 10_000)
        assertTrue(idDca1 >= 10_000)
        assertNotEquals(idA, idB)
        assertNotEquals(idA, idA2)
        assertNotEquals(idDca1, idDca2)
        assertNotEquals(idA, idDca1)
    }

    @Test
    fun pdfExtractionLimits_enforcesBytePageAndCharCaps() {
        PdfExtractionLimits.validateInputSize(ByteArray(1024))
        PdfExtractionLimits.validatePageCount(PdfExtractionLimits.MAX_PDF_PAGES)

        try {
            PdfExtractionLimits.validatePageCount(PdfExtractionLimits.MAX_PDF_PAGES + 1)
            fail("Expected IOException on excessive page count")
        } catch (_: IOException) {
            // Expected
        }

        val writer = BoundedStringWriter(maxChars = 16)
        writer.write("hello world")
        assertEquals("hello world", writer.toString())
        try {
            writer.write("123456")
            fail("Expected IOException on excessive extracted text")
        } catch (_: IOException) {
            // Expected
        }
    }

    @Test
    fun parseYahooPriceJson_normalizesPenceAndRejectsCurrencyMismatch() {
        val gbpPenceJson = """
            {"chart":{"result":[{"meta":{"currency":"GBp","regularMarketPrice":4250.0}}]}}
        """.trimIndent()
        assertEquals(
            42.50,
            PortfolioPulseBackgroundWorker.parseYahooPriceJson(gbpPenceJson, "GBP")!!,
            1e-6
        )

        val usdMismatchJson = """
            {"chart":{"result":[{"meta":{"currency":"USD","regularMarketPrice":150.0}}]}}
        """.trimIndent()
        assertNull(PortfolioPulseBackgroundWorker.parseYahooPriceJson(usdMismatchJson, "EUR"))

        val zeroPriceJson = """
            {"chart":{"result":[{"meta":{"currency":"EUR","regularMarketPrice":0.0}}]}}
        """.trimIndent()
        assertNull(PortfolioPulseBackgroundWorker.parseYahooPriceJson(zeroPriceJson, "EUR"))

        assertNull(PortfolioPulseBackgroundWorker.parseYahooPriceJson("{not-json", "EUR"))
    }

    @Test
    fun parseCoinGeckoBatchJson_parsesValidPricesAndSkipsInvalidEntries() {
        val body = """
            {
              "bitcoin": {"eur": 85230.5},
              "ethereum": {"eur": 0.0},
              "solana": {"usd": 140.0}
            }
        """.trimIndent()
        val parsed = PortfolioPulseBackgroundWorker.parseCoinGeckoBatchJson(
            body = body,
            coinIds = listOf("bitcoin", "ethereum", "solana", "missing"),
            vsCurrency = "eur"
        )
        assertEquals(1, parsed.size)
        assertEquals(85230.5, parsed["bitcoin"]!!, 1e-6)
        assertTrue(
            PortfolioPulseBackgroundWorker.parseCoinGeckoBatchJson("invalid", listOf("bitcoin"), "eur")
                .isEmpty()
        )
    }

    @Test
    fun coinGeckoMinorUnitCurrencies_requestMajorAndScaleToMinorUnits() {
        assertEquals("gbp", PortfolioPulseBackgroundWorker.resolveCoinGeckoRequestCurrency("GBp"))
        assertEquals("gbp", PortfolioPulseBackgroundWorker.resolveCoinGeckoRequestCurrency("GBX"))
        assertEquals("usd", PortfolioPulseBackgroundWorker.resolveCoinGeckoRequestCurrency("USc"))
        assertEquals("eur", PortfolioPulseBackgroundWorker.resolveCoinGeckoRequestCurrency("EUc"))
        assertEquals("zar", PortfolioPulseBackgroundWorker.resolveCoinGeckoRequestCurrency("ZAc"))
        assertEquals("gbp", PortfolioPulseBackgroundWorker.resolveCoinGeckoRequestCurrency("GBP"))

        // CoinGecko returns £50,000 GBP -> must scale to 5,000,000 GBp pence before comparing target!
        val scaledGbpPence = PortfolioPulseBackgroundWorker.scaleCoinGeckoPrice(50_000.0, "GBp")!!
        assertEquals(5_000_000.0, scaledGbpPence, 1e-6)
        assertTrue(
            PortfolioPulseBackgroundWorker.shouldTriggerAlert(
                price = scaledGbpPence,
                targetPrice = 4_900_000.0,
                triggerAbove = true
            )
        )
        assertFalse(
            PortfolioPulseBackgroundWorker.shouldTriggerAlert(
                price = scaledGbpPence,
                targetPrice = 5_100_000.0,
                triggerAbove = true
            )
        )

        assertEquals(6_000_000.0, PortfolioPulseBackgroundWorker.scaleCoinGeckoPrice(60_000.0, "USc")!!, 1e-6)
        assertEquals(5_500_000.0, PortfolioPulseBackgroundWorker.scaleCoinGeckoPrice(55_000.0, "EUc")!!, 1e-6)
        assertEquals(50_000.0, PortfolioPulseBackgroundWorker.scaleCoinGeckoPrice(50_000.0, "GBP")!!, 1e-6)
        assertNull(PortfolioPulseBackgroundWorker.scaleCoinGeckoPrice(null, "GBp"))
        assertNull(PortfolioPulseBackgroundWorker.scaleCoinGeckoPrice(Double.NaN, "GBp"))
    }

    @Test
    fun shouldTriggerAlert_checksThresholdsAndBounds() {
        assertTrue(PortfolioPulseBackgroundWorker.shouldTriggerAlert(100.0, 100.0, triggerAbove = true))
        assertTrue(PortfolioPulseBackgroundWorker.shouldTriggerAlert(105.0, 100.0, triggerAbove = true))
        assertFalse(PortfolioPulseBackgroundWorker.shouldTriggerAlert(99.9, 100.0, triggerAbove = true))

        assertTrue(PortfolioPulseBackgroundWorker.shouldTriggerAlert(100.0, 100.0, triggerAbove = false))
        assertTrue(PortfolioPulseBackgroundWorker.shouldTriggerAlert(95.0, 100.0, triggerAbove = false))
        assertFalse(PortfolioPulseBackgroundWorker.shouldTriggerAlert(100.1, 100.0, triggerAbove = false))

        assertFalse(PortfolioPulseBackgroundWorker.shouldTriggerAlert(null, 100.0, triggerAbove = false))
        assertFalse(PortfolioPulseBackgroundWorker.shouldTriggerAlert(Double.NaN, 100.0, triggerAbove = false))
        assertFalse(PortfolioPulseBackgroundWorker.shouldTriggerAlert(0.0, 100.0, triggerAbove = false))
    }

    @Test
    fun stalePreferenceKeysToPrune_dropsRemovedAlertsPlansAndExpiredDcaDates() {
        val today = java.util.Calendar.getInstance().apply {
            set(2026, java.util.Calendar.JUNE, 20, 12, 0, 0)
            set(java.util.Calendar.MILLISECOND, 0)
        }
        val activeAlertKey = PortfolioPulseBackgroundWorker.alertCooldownKey("alert-live")
        val deletedAlertKey = PortfolioPulseBackgroundWorker.alertCooldownKey("alert-deleted")
        val activeWatchKey = PortfolioPulseBackgroundWorker.dcaWatchSinceKey("plan-live")
        val deletedWatchKey = PortfolioPulseBackgroundWorker.dcaWatchSinceKey("plan-deleted")
        val recentDcaKey = PortfolioPulseBackgroundWorker.dcaCooldownKey("plan-live", "2026-06-15")
        val expiredDcaKey = PortfolioPulseBackgroundWorker.dcaCooldownKey("plan-live", "2026-05-01")
        val deletedPlanDcaKey = PortfolioPulseBackgroundWorker.dcaCooldownKey("plan-deleted", "2026-06-20")

        val toPrune = PortfolioPulseBackgroundWorker.stalePreferenceKeysToPrune(
            existingKeys = setOf(
                PortfolioPulseBackgroundWorker.KEY_PAYLOAD_ENC,
                activeAlertKey,
                deletedAlertKey,
                activeWatchKey,
                deletedWatchKey,
                recentDcaKey,
                expiredDcaKey,
                deletedPlanDcaKey,
                "notified_alert_legacy"
            ),
            activeAlertIds = setOf("alert-live"),
            activePlanKeys = setOf("plan-live"),
            today = today
        )

        assertFalse(PortfolioPulseBackgroundWorker.KEY_PAYLOAD_ENC in toPrune)
        assertFalse(activeAlertKey in toPrune)
        assertFalse(activeWatchKey in toPrune)
        assertFalse(recentDcaKey in toPrune)

        assertTrue(deletedAlertKey in toPrune)
        assertTrue(deletedWatchKey in toPrune)
        assertTrue(expiredDcaKey in toPrune)
        assertTrue(deletedPlanDcaKey in toPrune)
        assertTrue("notified_alert_legacy" in toPrune)
    }
}
