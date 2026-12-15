{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards #-}

-- | polar-beeminder: post each recent night's bedtime verdict from Polar AccessLink to a Beeminder goal.
--
-- Configuration (environment):
--
--   POLAR_TOKEN_FILE      file holding the Polar AccessLink access token
--   BEEMINDER_TOKEN_FILE  file holding the Beeminder auth token
--   BEEMINDER_GOAL        goal slug
--   BEEMINDER_USER        Beeminder username (default: me)
--   BEDTIME               latest sleep start counted as a success, HH:MM (default: 23:30)
--   LOOKBACK_DAYS         only post nights whose date is within this many days of today (default: 3)
--   DRY_RUN               if set to anything non-empty, log instead of posting
--
-- Logs one JSON line for the fetch from Polar and one per night.
module Main (main) where

import Control.Exception (try)
import Control.Monad (unless, when)
import Data.Aeson (Value, eitherDecode, encode, object, (.=))
import Data.Aeson.Types (parseEither)
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy.Char8 qualified as BL8
import Data.Char (digitToInt, isDigit)
import Data.Maybe (fromMaybe)
import Data.Time
import Network.HTTP.Simple
import System.Environment (lookupEnv)
import System.Exit (exitFailure)
import System.IO (hPutStrLn, stderr)

import PolarBeeminder

-- | Whether to post to Beeminder.
data Mode = DryRun | Live

data Config = Config
    { polarToken :: B8.ByteString
    , beeminderToken :: B8.ByteString
    , user :: String
    , goal :: String
    , bedtime :: TimeOfDay
    , lookbackDays :: Integer
    , mode :: Mode
    }

loadConfig :: IO Config
loadConfig = do
    polarToken <- requiredFile "POLAR_TOKEN_FILE"
    beeminderToken <- requiredFile "BEEMINDER_TOKEN_FILE"
    goal <- required "BEEMINDER_GOAL"
    user <- fromMaybe "me" <$> lookupEnv "BEEMINDER_USER"
    bedtimeS <- fromMaybe "23:30" <$> lookupEnv "BEDTIME"
    bedtime <-
        maybe (die' ("BEDTIME must be HH:MM, got " ++ bedtimeS)) pure $
            parseTimeM False defaultTimeLocale "%H:%M" bedtimeS
    lookbackS <- fromMaybe "3" <$> lookupEnv "LOOKBACK_DAYS"
    lookbackDays <- maybe (die' ("LOOKBACK_DAYS must be a whole number, got " ++ lookbackS)) pure (natural lookbackS)
    mode <- maybe Live (\s -> if null s then Live else DryRun) <$> lookupEnv "DRY_RUN"
    pure Config{..}
    where
        required k = lookupEnv k >>= maybe (die' (k ++ " is not set")) pure
        requiredFile k = do
            path <- required k
            tok <- B8.strip <$> B8.readFile path
            when (B8.null tok) (die' (k ++ " points at an empty file"))
            pure tok

-- | A string of decimal digits as the number it spells.
natural :: String -> Maybe Integer
natural s
    | not (null s) && all isDigit s = Just (foldl' (\n c -> 10 * n + toInteger (digitToInt c)) 0 s)
    | otherwise = Nothing

die' :: String -> IO a
die' msg = hPutStrLn stderr ("polar-beeminder: " ++ msg) >> exitFailure

logJson :: Value -> IO ()
logJson = BL8.putStrLn . encode

-- | The start of a response body, for a log line.
excerpt :: Response BL8.ByteString -> String
excerpt = BL8.unpack . BL8.take 500 . getResponseBody

-- | GET the user's last 28 days of nights from Polar.
getNights
    :: B8.ByteString
    -- ^ Polar access token
    -> IO (Response BL8.ByteString)
getNights token =
    httpLBS
        . setRequestHeader "Authorization" ["Bearer " <> token]
        . setRequestHeader "Accept" ["application/json"]
        $ "https://www.polaraccesslink.com/v3/users/sleep"

-- | Upsert a datapoint on the configured goal.
postDatapoint :: Config -> Datapoint -> IO (Response BL8.ByteString)
postDatapoint cfg dp = do
    req <-
        parseRequest $
            "POST https://www.beeminder.com/api/v1/users/" ++ cfg.user ++ "/goals/" ++ cfg.goal ++ "/datapoints.json"
    httpLBS $
        setRequestBodyURLEncoded
            [ ("auth_token", cfg.beeminderToken)
            , ("value", B8.pack (show dp.value))
            , ("daystamp", B8.pack dp.daystamp)
            , ("comment", B8.pack dp.comment)
            , ("requestid", B8.pack dp.requestId)
            ]
            req

-- | How posting one night ended.
data Outcome
    = Posted
    | -- | Beeminder already had this exact datapoint
      Unchanged
    | WouldPost
    | Failed String

-- | Read Beeminder's answer to a post. Its docs say an identical resend returns "duplicate datapoint", but not
-- with what status, so that is recognized by the body alone.
outcome :: Response BL8.ByteString -> Outcome
outcome resp
    | "duplicate datapoint" `B8.isInfixOf` BL8.toStrict (getResponseBody resp) = Unchanged
    | status >= 200 && status < 300 = Posted
    | otherwise = Failed ("HTTP " ++ show status ++ ": " ++ excerpt resp)
    where
        status = getResponseStatusCode resp

-- | Post one night, log how that went, and return how it ended.
postNight :: Config -> Night -> IO Outcome
postNight cfg night = do
    let dp = datapoint cfg.bedtime night
    result <- case cfg.mode of
        DryRun -> pure WouldPost
        Live -> either (\(e :: HttpException) -> Failed (show e)) outcome <$> try (postDatapoint cfg dp)
    logJson $
        object
            [ "event" .= ("night" :: String)
            , "daystamp" .= dp.daystamp
            , "value" .= dp.value
            , "comment" .= dp.comment
            , "result" .= case result of
                Posted -> "posted"
                Unchanged -> "unchanged"
                WouldPost -> "dry_run"
                Failed _ -> "failed" :: String
            , "error" .= case result of
                Failed e -> Just e
                _ -> Nothing
            ]
    pure result

main :: IO ()
main = do
    cfg <- loadConfig
    today <- utctDay <$> getCurrentTime
    resp <- getNights cfg.polarToken
    nights <- case getResponseStatusCode resp of
        200 ->
            either (\e -> die' ("could not parse Polar's nights: " ++ e)) pure $
                eitherDecode (getResponseBody resp) >>= parseEither parseNights
        204 -> pure []
        status -> die' ("Polar returned HTTP " ++ show status ++ ": " ++ excerpt resp)
    let toPost = recent today cfg.lookbackDays nights
    logJson $
        object
            [ "event" .= ("fetch" :: String)
            , "nights" .= length nights
            , "recent" .= length toPost
            ]
    outcomes <- traverse (postNight cfg) toPost
    unless (null [() | Failed _ <- outcomes]) exitFailure
