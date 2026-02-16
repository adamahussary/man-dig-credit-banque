ma_fonction <- function(df){
  nom <- deparse(substitute(df)) #Pour les titres de graphique
  #Détermination des lag
  res <-pacf(df$cols_eqb, lag.max=13, plot=FALSE)
  lag <- which(abs(res$acf) > 0.2)
  #On crée le jeu avec les lags
  data_lag<-df %>% arrange(date_commande)
  for (i in lag) {
    data_lag <- data_lag %>% mutate(
      !!paste0("lag",i) := lag(cols_eqb, i),
      !!paste0("lag",i,"_precipitation"):=lag(precipitation_cum,i),
      !!paste0("lag",i,"_temp_max"):= lag(temperature_max_cum,i),
      !!paste0("lag",i,"_temp_min"):= lag(temperature_min_cum,i),
      !!paste0("lag",i,"_temp_moy"):= lag(temperature_moy_cum,i),
      !!paste0("lag",i,"_quota"):= lag(quota,i),
      !!paste0("lag",i,"_prix"):= lag(prix,i),)}
  data_lag <- na.omit(data_lag)
  date_max=as.Date("2017-12-01")
  max_date = as.Date("2019-12-01")
  train <- data_lag[data_lag$date_commande <= date_max, ]
  test <- data_lag[data_lag$date_commande > date_max &
                     data_lag$date_commande <= max_date,]
  features <- setdiff(names(data_lag), c("cols_eqb","qte_commandee"
                                         ,"date_commande"))
  #On transforme en matrice pour xgboost
  dtrain <- xgb.DMatrix(data = as.matrix(train[, features]),
                        label = train$cols_eqb)
  dtest <- xgb.DMatrix(data = as.matrix(test[, features]))
  #On cherche les paramètres d'entrainement par validation croisée
  data_lag$mois <-as.factor(data_lag$mois) #Mise en facteur
  X <- data_lag[, setdiff(names(data_lag),c("cols_eqb",
                                            "qte_commandee"))]
  y <- data_lag$cols_eqb
  ind <- dummyVars(~ mois, data = X) #Ajout des indicatrices
  X_numeric <- predict(ind, newdata = X)
  X<- cbind(X,X_numeric)
  X<- X%>% select(-mois,-mois.1) #Pour éviter le lien linéaire

  #Choix des paramètres par combinaisons aléatoires
  ctrl <- trainControl(
    method = "cv",
    number = 10,
    search = "random",
    allowParallel = FALSE)
  xgb_model <- train(
    x = X_numeric,
    y = y,
    method = "xgbTree",
    metric = "RMSE",
    tuneLength = 100,
    trControl = ctrl)
  param<-xgb_model$bestTune
  
  #On fait prédiction
  model <- xgboost(
    data = dtrain,
    objective = "reg:squarederror",
    max_depth = param$max_depth,
    eta = param$eta,
    nrounds = param$nrounds,
    verbose = 0,
    gamma = param$gamma,
    colsample_bytree = param$colsample_bytree,
    min_child_weight=param$min_child_weight,
    subsample = param$subsample)
  prediction <- pmax(0,predict(model,dtest))

  #On vérifie graphiquement que ça correspond aux valeurs observées
  plot(test$date_commande, test$cols_eqb, type = "l", col ="black",
       lwd = 2, xlab = "Date de Commande", ylab = "Quantité
       commandée en cols", main = paste("Validation pour : ",nom))
  lines(test$date_commande, prediction, col = "red", lwd = 2)
  legend("topleft", legend = c("Observé", "XGBoost"), col = c("black", "red"), lty = 1)
  
  #statistiques d'erreur
  tab<-data.frame(Date=test$date_commande, reelle=test$cols_eqb,xgboost= prediction)
  tab<- tab %>% mutate(erreur=abs(reelle-xgboost), pourcentage = ifelse( reelle == 0, NA, erreur/reelle))
  stat <- data.frame(
  moyenne = mean(tab$pourcentage, na.rm=TRUE),
  ecart_type = sd(tab$pourcentage, na.rm= TRUE),
  max = max(tab$pourcentage, na.rm= TRUE),
  min = min(tab$pourcentage, na.rm=TRUE))
  print(stat)
  
  #On fait ensuite la vraie prédiction sur 36 mois, on définit la base des exo pour la prédiction
  meteo_commande <- read_csv("meteo_commande.csv",
  col_types = cols(annee_mois =
  col_date(format = "%Y-%m")))
  meteo<-meteo_commande[meteo_commande$annee_mois > max_date,]
  meteo <- meteo %>%
  mutate(annee_quota =ifelse(format(annee_mois,"%m")>"07",
  as.numeric(format(annee_mois, "%Y")) - 1,
  as.numeric(format(annee_mois, "%Y"))),
  annee = as.numeric(format(annee_mois, "%Y")),
  mois = as.integer(format(annee_mois, "%m")))
  meteo<-merge(meteo, quota, by.x = "annee_quota", by.y="annee",
               all.x=TRUE)
  meteo<-merge(meteo, prix, by = "annee", all.x=TRUE)
  exogenes <-meteo %>% rename(date_commande=annee_mois)
  #On définit la nouvelle base de prédictions
  data_pred<-data_lag %>% select(setdiff(names(data_lag),"qte_commandee"))
  liste<- list()
  #on définit les lags (on fait une valeur par une valeur)
  for (i in 1:36) {
    n <- nrow(data_pred)
    vecteur <- exogenes[i,]
    if (length(lag != 0)) {
      for (j in lag) {
        liste[[paste0("lag",j)]] <- data_pred[n-j, "cols_eqb"]
        liste[[paste0("lag",j,"_precipitation")]] <- data_pred[n-j,
                                                               "precipitation_cum"]
        liste[[paste0("lag",j,"_temp_max")]] <- data_pred[n-j,
                                                          "temperature_max_cum"]
        liste[[paste0("lag",j,"_temp_min")]] <- data_pred[n-j,
                                                          "temperature_min_cum"]
        liste[[paste0("lag",j,"_temp_moy")]] <- data_pred[n-j,
                                                          "temperature_moy_cum"]
        liste[[paste0("lag",j,"_quota")]] <- data_pred[n-j, 'quota']
        liste[[paste0("lag",j,"_prix")]] <- data_pred[n-j,"prix"]}
      vecteurs <- as.data.frame(liste)
      #on merge toutes les colonnes ensemble pour faire un vecteur d’une ligne pour le mois prochain
      vecteur<-cbind(exogenes[i,],vecteurs)}
    vecteur<- vecteur %>% mutate(annee = as.integer(format(date_commande,"%Y")),
             mois=as.integer(format(date_commande,"%m")))
    #on selectionne les colonnes
    vecteur <- vecteur %>% select(setdiff(names(vecteur),
                                          "date_commande"))
    #pour que ça soit dans le bon sens
    vecteur <- vecteur[,colnames(dtrain)]
    #On transforme en matrice pour la prédiction
    vecteur <- as.matrix(vecteur)
    prediction <- predict(model, vecteur)
    #on remet en dataframe pour ajouter la colonne
    vecteur<-as.data.frame(vecteur)
    vecteur$cols_eqb <- prediction
    vecteur$date_commande <- exogenes %>% pull(date_commande)%>%.[i]
    #pour que ça soit dans le bon ordre
    vecteur<- vecteur[,colnames(data_pred)]
    data_pred<-rbind(data_pred,vecteur)} #on ajoute la ligne
  #on récupère seulement les 36 dernières valeurs :
  df_future_xgb <-tail(data_pred,36)
  df_future_xgb$cols_eqb <- pmax(0,df_future_xgb$cols_eqb)

  #graphique
  ggplot() + geom_line(data = data_lag, aes(x = date_commande,
                                            y = cols_eqb), color = "black") +
  geom_line(data = df_future_xgb, aes(x = date_commande,
                                        y = cols_eqb), color = "red", linetype = "dashed") +
  labs(title = paste("Prévision XGBoost pour :", nom),
         subtitle = "Noir : Observé | Rouge pointillé : Prévu",
         x = "Date", y = "Quantité commandée en cols") + theme_minimal()}

