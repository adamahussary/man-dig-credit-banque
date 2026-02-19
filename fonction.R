# --- 1. Bibliothèques ---
library(tidyverse)
library(xgboost)
library(lubridate)

# --- 2. Chargement et Simulation des données ---
df_meteo <- read.csv("meteo_commande.csv") %>%
  mutate(date_commande = as.Date(annee_mois)) %>%
  select(-annee_mois)

# Simulation des ventes (Cible)
set.seed(123)
df_meteo <- df_meteo %>%
  mutate(
    mois_num = as.numeric(format(date_commande, "%m")),
    cols_eqb = 1000 + (temperature_moy_cum * 45) + (sin(2*pi*mois_num/12) * 550) + rnorm(n(), 0, 50)
  )

# Données exogènes (Quota et Prix)
quota <- data.frame(annee = 2014:2026, quota = runif(13, 10000, 15000))
prix <- data.frame(annee = 2014:2026, prix = runif(13, 15, 25))

# --- 3. Fonction de Prédiction Native ---
ma_fonction_xgboost_native <- function(df) {
  
  # A. Préparation et Lags
  df_prep <- df %>%
    mutate(annee = as.numeric(format(date_commande, "%Y")),
           mois_num = as.numeric(format(date_commande, "%m")),
           annee_quota = ifelse(mois_num > 7, annee, annee - 1)) %>%
    left_join(quota, by = c("annee_quota" = "annee")) %>%
    left_join(prix, by = "annee") %>%
    mutate(lag_1 = lag(cols_eqb, 1),
           lag_12 = lag(cols_eqb, 12)) %>%
    na.omit()
  
  # B. Définition des features (uniquement numériques)
  features <- c("precipitation_cum", "temperature_max_cum", "temperature_min_cum", 
                "temperature_moy_cum", "quota", "prix", "mois_num", "lag_1", "lag_12")
  
  # C. Séparation Train / Test
  train_df <- df_prep %>% filter(date_commande <= as.Date("2023-12-01"))
  test_df  <- df_prep %>% filter(date_commande > as.Date("2023-12-01"))
  
  # D. Création des matrices XGBoost (Format DMatrix - Évite le bug caret)
  dtrain <- xgb.DMatrix(data = as.matrix(train_df[, features]), label = train_df$cols_eqb)
  dtest  <- xgb.DMatrix(data = as.matrix(test_df[, features]), label = test_df$cols_eqb)
  
  # E. Entraînement avec les paramètres optimaux
  params <- list(
    objective = "reg:squarederror",
    eta = 0.1,
    max_depth = 4,
    subsample = 0.8,
    colsample_bytree = 0.8
  )
  
  # Entraînement (nrounds déterminé par l'expérience ou xgb.cv)
  cat("Entraînement du modèle XGBoost natif...\n")
  final_model <- xgb.train(
    params = params,
    data = dtrain,
    nrounds = 150,
    watchlist = list(val = dtest, train = dtrain),
    print_every_n = 50,
    early_stopping_rounds = 20,
    verbose = 1
  )
  
  # F. Prédictions
  preds <- predict(final_model, dtest)
  
  results <- test_df %>%
    mutate(Pred = pmax(0, preds)) %>%
    select(date_commande, cols_eqb, Pred)
  
  # G. Résultats et Statistiques
  mape <- mean(abs(results$cols_eqb - results$Pred) / results$cols_eqb) * 100
  cat(paste0("\nErreur moyenne (MAPE) : ", round(mape, 2), "%\n"))
  
  # H. Graphique
  plot(results$date_commande, results$cols_eqb, type = "l", lwd = 2, col = "black",
       main = "Prédiction Native XGBoost (Sans Caret)", xlab = "Date", ylab = "Ventes")
  lines(results$date_commande, results$Pred, col = "red", lwd = 2, lty = 2)
  legend("topright", legend = c("Réel", "XGBoost"), col = c("black", "red"), lty = c(1,2))
  
  return(final_model)
}

# --- 4. Exécution ---
model_final <- ma_fonction_xgboost_native(df_meteo)
