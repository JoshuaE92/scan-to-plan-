# How to validate that synthetic / simulated training data actually helps

Notes for METIL. Question to answer: "How would I validate your synthetic data if I don't have your trained models?"
Bottom line: none of these methods needs the other team's model. You train your own simple model. Most of them do need SOME real data, even a small labeled set.
[UNCONFIRMED] = not verified on a source page. **Which technique the DOE presenter actually named is unknown.** The best guess is TSTR, or an ablation ("with vs without synthetic"), because those are the usual answers to that exact question.

---

## 1. Techniques

### 1a. TSTR: Train on Synthetic, Test on Real (most likely the named technique)
- **Plain:** Train a model only on the fake data, then grade it on real data it never saw. If it scores well, the fake data carried real information.
  - "a model is wholly trained on synthetic data and then evaluated on a real, held-out test set" — https://www.emergentmind.com/topics/train-on-synthetic-test-on-real-tstr
  - Compare it with TRTR (train on real, test on real). The gap or ratio between the two measures how useful the synthetic data is. — https://www.emergentmind.com/topics/train-on-synthetic-test-on-real-tstr
  - The idea was proposed by Esteban et al. 2017: "evaluate on a real test set the performance of a model trained on the synthetic data, and vice-versa." Their abstract does not use the acronyms. — https://arxiv.org/abs/1706.02633v1
- **Tiny example:** Train a random forest on 2,000 simulated XRD patterns labeled by crystal system and test it on 50 real RRUFF patterns. Then train the same forest on 40 real patterns and test it on the same real set. Compare the two accuracies.
- **Other team's model?** No. **Real data?** Yes: a labeled real test set. Tens of samples are workable, hundreds are better.

### 1b. TRTS: Train on Real, Test on Synthetic (the reverse)
- **Plain:** Train on real data, then test on the fake data. If the real-trained model does badly on the fakes, the fakes look unlike reality or cover strange cases.
  - Recommended "for dataset auditing" — https://www.emergentmind.com/topics/train-on-synthetic-test-on-real-tstr ; the "vice-versa" part of Esteban et al. — https://arxiv.org/abs/1706.02633v1
- **Example:** Train on 40 real patterns, test on 1,000 simulated patterns. A low score suggests the simulator is off.
- **Other team's model?** No. **Real data?** Yes: a labeled real training set, which is harder when real data is scarce.

### 1c. Sim-to-real gap
- **Plain:** The drop in performance between testing on simulated data and testing on real data. A small drop means the simulator is realistic.
  - SimXRD-4M trains on simulated patterns and tests on experimental RRUFF patterns. It reports that "the models generally achieve consistent performance on both SimXRD and RRUFF." — https://arxiv.org/html/2406.15469v2
  - Szymanski et al. (Ceder group) report that the CNN's 94% on experimental single-phase spectra matched its 94% on simulated single-phase spectra (93.4% overall on experimental data, vs 71.4% for JADE software). — https://ceder.berkeley.edu/publications/2021_szymanski_xrd_ML.pdf
- **Other team's model?** No. **Real data?** Yes, a labeled real test set.

### 1d. Hold-out real test set + cross-validation
- **Plain:** Never grade on data you trained on. Lock away some real data as the final exam. Cross-validation repeats the split k times and averages the scores.
  - "Learning the parameters of a prediction function and testing it on the same data is a methodological mistake… it is common practice… to hold out part of the available data as a test set." Tool: `cross_val_score(clf, X, y, cv=5)`. — https://scikit-learn.org/stable/modules/cross_validation.html
- **Key rule [UNCONFIRMED as a sourced rule, standard practice]:** synthetic data goes only in the training folds. The test fold must be all real, or the score is inflated.
- **Real data?** Yes. With little real data, cross-validation gets more out of it.

### 1e. Ablation: with vs without synthetic data (the other likely candidate)
- **Plain:** Run the same model twice, once trained on real data only and once on real plus synthetic, and test both on the same real test set. The difference is what the synthetic data added.
  - Oviedo et al. 2019: physics-informed augmentation raised accuracy "by up to 23%" (dimensionality), and by 19% for space group, relative to no augmentation. — https://arxiv.org/abs/1811.08425v2
  - Oviedo's three test setups: Case 2 trains on simulated data only and tests on experimental data, which gave the lowest accuracy. Case 3 trains on simulated data plus 80% of experimental data and tests on the other 20%. — https://arxiv.org/abs/1811.08425v2
- **Example:** Elastic net on 40 real patterns gives R² = 0.60; on 40 real + 2,000 simulated it gives R² = 0.75, both on the same 20 held-out real patterns. (These numbers are illustrative, not from a source.)
- **Other team's model?** No. **Real data?** Yes, a small labeled real set.

### 1f. Learning curve vs amount of synthetic data
- **Plain:** Plot the real-test score as you add more synthetic samples (0, 100, 500, 2,000…). A curve that rises then flattens shows the data helps and where the help runs out.
  - Learning curve definition: "shows the validation and training score of an estimator for varying numbers of training samples… how much we benefit from adding more training data." Tool: `sklearn.model_selection.learning_curve`. — https://scikit-learn.org/stable/modules/learning_curve.html
  - Oviedo: "The critical augmented-dataset size seems to be around 700 augmented spectra." — https://arxiv.org/abs/1811.08425v2
- **Real data?** Yes, a fixed real test set. Write your own loop over the synthetic count, because sklearn's `learning_curve` varies the size of the whole training set, not only the synthetic part.

### 1g. Distribution similarity checks (does fake look like real?)
These need **real samples but no labels** and no model of the other team's.
- **PCA / t-SNE overlap:** Project real and fake samples into 2D and see whether they overlap.
  - SimXRD-4M Appendix B.9 compares t-SNE plots of SimXRD and RRUFF and finds "some discrepancies," which it attributes to "the limited data in RRUFF." — https://arxiv.org/html/2406.15469v2
- **Classifier two-sample test (C2ST), "can a classifier tell real from fake?":** Label real samples 1 and fake samples 0, then train a classifier. If held-out accuracy is near 50%, they look alike.
  - Under the null hypothesis, "the classification accuracy of a binary classifier on a held-out subset of this dataset should remain near chance-level." — https://arxiv.org/abs/1610.06545v4
- **MMD (maximum mean discrepancy):** A single-number distance between two sets of samples, using a kernel. 0 means they look identical.
  - MMD is "the largest difference in expectations over functions in the unit ball of a reproducing kernel Hilbert space." — https://www.jmlr.org/papers/v13/gretton12a.html
- **FID-like metrics:** Compare the mean and covariance of features extracted from real and fake images. Lower means more similar.
  - FID "captures the similarity of generated images to real ones better than the Inception Score." — https://arxiv.org/abs/1706.08500v6
  - Caveat [UNCONFIRMED]: FID relies on an ImageNet image network, so it doesn't apply directly to 1D XRD patterns. An "FID-like" version would use PCA features instead.
- **Limit:** Looking similar does not prove the data helps a model. Pair these checks with TSTR or an ablation.

### 1h. Domain randomization / domain adaptation
- **Domain randomization:** Add lots of random variation to the simulator so the real world looks like "just another variation."
  - "a simple technique for training models on simulated images"; it produced a real-world object detector "accurate to 1.5cm" using simulator data only. — https://arxiv.org/abs/1703.06907v1
  - XRD version: Szymanski et al. augment simulated spectra with physics-informed perturbations (strain, texture, and similar) plus hypothetical solid solutions. — https://arxiv.org/abs/2103.16664v1 ; adding the solid solutions raised accuracy on non-stoichiometric samples from 11/20 to 19/20. — https://ceder.berkeley.edu/publications/2021_szymanski_xrd_ML.pdf
- **Domain adaptation:** Train on labeled sim data plus unlabeled real data, so the model learns features that don't care which domain the input came from.
  - "trained on labeled data from the source domain and unlabeled data from the target domain… no labeled target-domain data is necessary." — https://arxiv.org/abs/1505.07818
- These are mostly ways to **close** the sim-to-real gap. You still validate them with TSTR or an ablation.

### 1i. Data augmentation baseline
- **Plain:** Check whether your fancy simulator beats cheap tricks like adding noise. If it doesn't, the simulator isn't earning its keep.
  - Oviedo: physics-informed augmentation beat traditional noise-based augmentation by >12% absolute on average (Table S6). — https://arxiv.org/abs/1811.08425v2
- **Real data?** Same real test set as the ablation.

### 1j. Physics / consistency checks: answer keys and round-trip
- **Known answer key:** You set the parameters, so you know the truth. Check that the model or fitting tool recovers it.
- **Round-trip:** Simulate a pattern with known lattice parameters, fit it (Rietveld or ML), and check the recovered parameters match the inputs.
  - RAPID (Mun, Nam, Choi, J. Appl. Cryst. 2026) trains a CNN on ~10,000 simulated patterns per structure with perturbed lattice and profile parameters, then checks it on experimental data. For CeO2, a = 5.41143 Å from Rietveld vs 5.411551 Å from the CNN. — https://journals.iucr.org/j/issues/2026/02/00/yr5164/index.html
  - SimXRD-4M case study: simulation inputs came from refining an experimental Li2MnO3 pattern, and the resulting simulated profile showed "extreme similarity" to the measurement. — https://arxiv.org/html/2406.15469v2 ; Appendix B.8 compares Pysimxrd vs GSAS-II on Mn2O3 and RuO2 using R-factors. — https://arxiv.org/html/2406.15469v2
- **Real data?** The pure round-trip needs none. Comparing against a real refined pattern needs one or more real patterns.
- **Limit [UNCONFIRMED, reasoning]:** A round-trip shows the simulator and fitting code agree with each other. It does not show that the simulator matches reality.

### 1k. Interpretability sanity check
- Check that the model looks at physically sensible features, such as real peak positions.
  - Oviedo uses class activation maps (CAMs), averaged per class, to show which peaks drive each decision and to diagnose misclassifications. — https://arxiv.org/abs/1811.08425v2

---

## 2. XRD benchmarks that do this

| Work | What's synthetic | Real check | Result | Source |
|---|---|---|---|---|
| SimXRD-4M (ICLR 2025) | Simulated powder patterns (Pysimxrd) | Test on RRUFF experimental (RRUFF had 3,002 patterns as of Mar 2024) | "comparable or even better results on the real dataset"; t-SNE shows some discrepancies | https://arxiv.org/html/2406.15469v2 |
| Szymanski et al. 2021 (Ceder) | Simulated spectra + physics-informed perturbations, ensemble CNN | Experimental spectra: 51 single-phase + 10 two-phase + 15 three-phase | 93.4% CNN vs 71.4% JADE on experimental | https://ceder.berkeley.edu/publications/2021_szymanski_xrd_ML.pdf , https://arxiv.org/abs/2103.16664v1 |
| Oviedo et al. 2019 (npj Comput Mater) | Physics-informed augmentation (peak scaling, peak elimination, shifting) | 115 real thin-film metal halides | >93% dimensionality, >89% space group; up to +23% vs no augmentation | https://arxiv.org/abs/1811.08425v2 |
| Lee et al. 2020 (Nat. Commun.) | CNN trained on simulated multiphase patterns | 100 real lab-measured mixtures | "nearly 100%" phase ID | https://pmc.ncbi.nlm.nih.gov/articles/PMC6941984 |
| RAPID 2026 (J. Appl. Cryst.) | ~10k simulated patterns per structure | Experimental CeO2, Tb2BaCoO5, PbSO4 vs Rietveld | Lattice parameters match Rietveld closely | https://journals.iucr.org/j/issues/2026/02/00/yr5164/index.html |

---

## 3. What to do alone in a 3-week demo (Mac, Python, scikit-learn)

1. **TSTR + ablation in one experiment (main result).** Lock ~20% of the real patterns (e.g., a RRUFF subset) as the test set. Train RF / elastic net / small MLP three ways: real only, synthetic only (TSTR), and real + synthetic. Report all three on the same real test set.
2. **Synthetic-amount curve.** Keep real training data fixed, add 0 / 100 / 500 / 1,000 / 2,000 synthetic samples, and plot real-test accuracy. Optional: add a "noise-only augmentation" line as the cheap baseline.
3. **"Can a classifier tell real from fake?" (C2ST) + a PCA plot.** Train a random forest on real (1) vs synthetic (0). Near 50% held-out accuracy means realistic data, and feature importances show where they differ. A PCA scatter of the two sets gives the visual.

(If time allows: a round-trip check where you simulate with known lattice parameters and check your model recovers them.)

## 4. One-line pitch answer
"I don't need your model. I train my own simple model on the synthetic data and test it only on real, held-out data I never trained on (train-on-synthetic, test-on-real). I compare that with and without the synthetic data, so if the real-data score goes up, the fake data is helping."
