# ==============================================================================
# FICHIER : comparaison_modeles.R
# DESCRIPTION : Comparaison de XGBoost avec Random Forest et Régression Linéaire
# ==============================================================================

library("pacman")

# --- 1. Installation/Chargement des bibliothèques ---
if (!require("pacman")) install.packages("pacman")
pacman::p_load(tidyverse, xgboost, randomForest, lubridate, Metrics)

# --- 2. Chargement et Préparation des données ---
# On reproduit la structure de votre fichier initial pour qu'il soit autonome
df_meteo <- read.csv("meteo_commande.csv") %>%
  mutate(date_commande = as.Date(annee_mois)) %>%
  select(-annee_mois)

# Simulation de la cible (identique à votre code pour cohérence)
set.seed(123)
df_meteo <- df_meteo %>%
  mutate(
    mois_num = as.numeric(format(date_commande, "%m")),
    cols_eqb = 1000 + (temperature_moy_cum * 45) + (sin(2*pi*mois_num/12) * 550) + rnorm(n(), 0, 50)
  )

# Données exogènes
quota <- data.frame(annee = 2014:2026, quota = runif(13, 10000, 15000))
prix <- data.frame(annee = 2014:2026, prix = runif(13, 15, 25))

# --- 3. Feature Engineering ---
df_prep <- df_meteo %>%
  mutate(annee = as.numeric(format(date_commande, "%Y")),
         mois_num = as.numeric(format(date_commande, "%m")),
         annee_quota = ifelse(mois_num > 7, annee, annee - 1)) %>%
  left_join(quota, by = c("annee_quota" = "annee")) %>%
  left_join(prix, by = "annee") %>%
  mutate(lag_1 = lag(cols_eqb, 1),
         lag_12 = lag(cols_eqb, 12)) %>%
  na.omit()

features <- c("precipitation_cum", "temperature_max_cum", "temperature_min_cum", 
              "temperature_moy_cum", "quota", "prix", "mois_num", "lag_1", "lag_12")

# Séparation Train (historique) / Test (année 2024 pour évaluation)
train_df <- df_prep %>% filter(date_commande <= as.Date("2023-12-01"))
test_df  <- df_prep %>% filter(date_commande > as.Date("2023-12-01"))

# --- 4. Entraînement des Modèles ---

# A. XGBoost
dtrain <- xgb.DMatrix(data = as.matrix(train_df[, features]), label = train_df$cols_eqb)
dtest  <- xgb.DMatrix(data = as.matrix(test_df[, features]), label = test_df$cols_eqb)
xgb_model <- xgb.train(params = list(objective = "reg:squarederror", eta = 0.1), 
                       data = dtrain, nrounds = 150, verbose = 0)

# B. Random Forest
rf_model <- randomForest(as.formula(paste("cols_eqb ~", paste(features, collapse="+"))), 
                         data = train_df, ntree = 500)

# C. Régression Linéaire (Modèle de référence/Baseline)
lm_model <- lm(as.formula(paste("cols_eqb ~", paste(features, collapse="+"))), 
               data = train_df)

# --- 5. Prédictions et Comparaison ---

results <- test_df %>%
  select(date_commande, Reallite = cols_eqb) %>%
  mutate(
    Pred_XGBoost = pmax(0, predict(xgb_model, dtest)),
    Pred_RandomForest = pmax(0, predict(rf_model, test_df)),
    Pred_LinearReg = pmax(0, predict(lm_model, test_df))
  )

# --- 6. Calcul des Métriques de Performance ---

calculer_perf <- function(actual, predicted, model_name) {
  data.frame(
    Algorithme = model_name,
    RMSE = round(rmse(actual, predicted), 2),
    MAE  = round(mae(actual, predicted), 2),
    MAPE = paste0(round(mean(abs(actual - predicted) / actual) * 100, 2), "%")
  )
}

tableau_comparatif <- rbind(
  calculer_perf(results$Reallite, results$Pred_XGBoost, "XGBoost"),
  calculer_perf(results$Reallite, results$Pred_RandomForest, "Random Forest"),
  calculer_perf(results$Reallite, results$Pred_LinearReg, "Régression Linéaire")
)

# --- 7. Visualisation Graphique ---

results_long <- results %>%
  pivot_longer(cols = starts_with("Pred"), names_to = "Modele", values_to = "Prediction")

ggplot(results, aes(x = date_commande)) +
  geom_line(aes(y = Reallite, color = "Réalité"), size = 1.2) +
  geom_line(aes(y = Pred_XGBoost, color = "XGBoost"), linetype = "dashed") +
  geom_line(aes(y = Pred_RandomForest, color = "Random Forest"), linetype = "dotted") +
  geom_line(aes(y = Pred_LinearReg, color = "Régression Linéaire"), linetype = "dotdash") +
  scale_color_manual(values = c("Réalité" = "black", "XGBoost" = "red", 
                                "Random Forest" = "blue", "Régression Linéaire" = "darkgreen")) +
  labs(title = "Comparaison des Algorithmes de Prédiction",
       subtitle = "Évaluation sur les données de test (2024)",
       x = "Date", y = "Ventes", color = "Modèles") +
  theme_minimal()

# --- 8. Affichage du tableau final ---
print("--- TABLEAU COMPARATIF DES PERFORMANCES ---")
print(tableau_comparatif)
