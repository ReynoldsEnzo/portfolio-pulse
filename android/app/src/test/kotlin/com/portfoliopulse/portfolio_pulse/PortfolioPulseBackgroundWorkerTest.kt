package com.portfoliopulse.portfolio_pulse

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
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
    fun computeDueDcaDateOnOrBeforeToday_handlesMonthlyQuarterlyAndDayClamping() {
        // Monthly plan starting 2025-01-15: due on 2026-06-15, not on 2026-06-14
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

        // Quarterly plan starting 2025-01-10: due in Apr/Jul/Oct, NOT in Feb/Mar
        assertEquals(
            "2026-04-10",
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-10",
                intervalMonths = 3,
                today = utcDay(2026, 4, 10)
            )
        )
        assertNull(
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-10",
                intervalMonths = 3,
                today = utcDay(2026, 3, 10)
            )
        )

        // Day 31 clamps to 28 so February still triggers reliably
        assertEquals(
            "2026-02-28",
            PortfolioPulseBackgroundWorker.computeDueDcaDateOnOrBeforeToday(
                startDateIso = "2025-01-31",
                intervalMonths = 1,
                today = utcDay(2026, 2, 28)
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
}
