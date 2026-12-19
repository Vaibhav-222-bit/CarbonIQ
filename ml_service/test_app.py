import os
import unittest
os.environ.setdefault("ML_SECRET", "test-secret-0123456789-0123456789")
from app import forecast, optimise, Optimization, Action, analyse, History, Month

class ModelTests(unittest.TestCase):
    def test_insufficient_history(self):
        self.assertEqual(forecast([1, 2])["status"], "insufficient history")

    def test_forecast(self):
        r = forecast([10, 11, 12, 13, 14, 15, 16, 17])
        self.assertEqual(len(r["forecast"]), 3)
        self.assertIn("holdoutMAE", r)

    def test_missing_month(self):
        r = analyse(History(months=[Month(month="2026-01", emissions=1),
                                   Month(month="2026-03", emissions=2)]),
                    "Bearer " + os.environ["ML_SECRET"])
        self.assertEqual(r["status"], "insufficient history")

    def test_production_intensity_requires_matching_units(self):
        months = [Month(month=f"2026-{i:02d}", emissions=10+i,
                        production=100, productionUnit="tonne") for i in range(1, 9)]
        result = analyse(History(months=months), "Bearer " + os.environ["ML_SECRET"])
        self.assertEqual(len(result["intensity"]["tonnesPerUnit"]), 8)
        months[0].productionUnit = "piece"
        result = analyse(History(months=months), "Bearer " + os.environ["ML_SECRET"])
        self.assertIn("Insufficient", result["intensity"]["status"])

    def test_optimisation(self):
        data = Optimization(budget=10, actions=[
            Action(name="A", reductionTonnes=4, cost=6, annualSavings=2),
            Action(name="B", reductionTonnes=5, cost=4, annualSavings=3)])
        r = optimise(data, "Bearer " + os.environ["ML_SECRET"])
        self.assertEqual(r["reductionTonnes"], 9)

if __name__ == "__main__":
    unittest.main()

