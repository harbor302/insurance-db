# Cloud execution

Name: Yuhan Ma | NetID: ym3447  
Team: Yuhan Ma and Harbor Liu

`executed_cloud_analytics.ipynb` contains four executed code cells, their outputs, and a frozen embedded upload
bundle. It extracts the public snapshot, installs pinned dependencies, runs the exact submitted training code,
stores result artifacts, displays plots, and downloads a result archive. All results are preserved in `results/`.
The embedded bundle contains public lake data plus two synthetic plan/county links, not the insurance database.

Actual completion: December 3, 2026 at 16:25:53 UTC (11:25:53 America/New_York).
Provider: Google Colab hosted CPU, Google Compute Engine runtime.
`cloud_validation.json` records script/hash verification and local/cloud metric agreement (tolerance 1e-9).
`evidence/index.json` indexes real connected, completed, and released screenshots. The final observed UI displays
Reconnect after Runtime > Disconnect and delete runtime.

To repeat, open the notebook in Colab and Run all. Download the results and executed notebook, then explicitly
disconnect and delete that new runtime. This small batch prototype demonstrates public-cloud analytics;
it is not a distributed production benchmark or an always-on service.

The separate `model-verification/` notebook checks the exact locally trained model bytes included under `ml/`.
It reloads both artifacts, recomputes NMF reconstruction and county metrics, and checks all 32 generated hashes.
This verification does not retrain or replace either submitted model. Its receipt, executed notebook and actual
resource-release evidence accompany the original training run.

The original verifier printed `graphics_review` automatically, so that field in the saved notebook and receipt cannot confirm a visual inspection.
