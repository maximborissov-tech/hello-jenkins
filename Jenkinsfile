pipeline {
  agent any

  options {
    disableConcurrentBuilds()          // builds wait in queue, previous build is NOT aborted
    timestamps()
    buildDiscarder(logRotator(numToKeepStr: '50'))
  }

  parameters {
    choice(name: 'MODE', choices: ['deploy', 'rollback'],
           description: 'deploy = build and release current commit; rollback = run an existing image by tag')
    string(name: 'ROLLBACK_TAG', defaultValue: '',
           description: 'Only for rollback, e.g. build-1-abcdef123456')
  }

  environment {
    APP_REPO     = 'hello-app'
    NGINX_REPO   = 'hello-nginx'
    STAND_COMPOSE = 'deploy/compose.yaml'
    SERVICE_URL  = 'http://host.docker.internal:8080'
  }

  stages {
    stage('Info') {
      steps {
        script {
          env.GIT_SHA   = sh(script: 'git rev-parse HEAD', returnStdout: true).trim()
          env.SHORT_SHA = env.GIT_SHA.take(12)
          env.IMAGE_TAG = "build-${env.BUILD_NUMBER}-${env.SHORT_SHA}"
        }
        echo "MODE=${params.MODE}"
        echo "Git commit (full): ${env.GIT_SHA}"
        sh 'git log -1 --oneline'
      }
    }

    // ---------------- DEPLOY ----------------
    stage('Nginx config test') {
      when { expression { params.MODE == 'deploy' } }
      steps {
        echo "Image tag for this build: ${env.IMAGE_TAG}"
        sh '''
          docker build -t "$NGINX_REPO:$IMAGE_TAG" nginx
          docker run --rm "$NGINX_REPO:$IMAGE_TAG" nginx -t
        '''
      }
    }

    stage('Build app image') {
      when { expression { params.MODE == 'deploy' } }
      steps {
        sh '''
          docker build \
            --label org.opencontainers.image.revision="$GIT_SHA" \
            -t "$APP_REPO:$IMAGE_TAG" app
          echo "Built image $APP_REPO:$IMAGE_TAG from commit $GIT_SHA"
        '''
      }
    }

    stage('Deploy') {
      when { expression { params.MODE == 'deploy' } }
      steps {
        sh '''
          docker tag "$NGINX_REPO:$IMAGE_TAG" "$NGINX_REPO:current"
          APP_IMAGE="$APP_REPO:$IMAGE_TAG" APP_VERSION="$IMAGE_TAG" \
            docker compose -f "$STAND_COMPOSE" up -d --pull never --force-recreate
          docker compose -f "$STAND_COMPOSE" ps 2>/dev/null || true
        '''
      }
    }

    // ---------------- ROLLBACK ----------------
    stage('Rollback: validate tag') {
      when { expression { params.MODE == 'rollback' } }
      steps {
        script {
          def tag = (params.ROLLBACK_TAG ?: '').trim()
          if (!tag) {
            error('ROLLBACK_TAG is empty. Service was NOT changed.')
          }
          if (!(tag ==~ /[A-Za-z0-9_.-]+/)) {
            error("ROLLBACK_TAG '${tag}' has invalid characters. Service was NOT changed.")
          }
          env.IMAGE_TAG = tag
          def rc = sh(script: 'docker image inspect "$APP_REPO:$IMAGE_TAG" > /dev/null 2>&1', returnStatus: true)
          if (rc != 0) {
            error("Image ${env.APP_REPO}:${tag} not found locally. Service was NOT changed.")
          }
        }
        echo "Rollback to image tag: ${env.IMAGE_TAG}"
        sh '''
          echo "Image was built from commit: $(docker image inspect -f '{{ index .Config.Labels "org.opencontainers.image.revision" }}' "$APP_REPO:$IMAGE_TAG")"
        '''
      }
    }

    stage('Rollback') {
      when { expression { params.MODE == 'rollback' } }
      steps {
        sh '''
          APP_IMAGE="$APP_REPO:$IMAGE_TAG" APP_VERSION="$IMAGE_TAG" \
            docker compose -f "$STAND_COMPOSE" up -d --pull never --no-deps --force-recreate app
          docker compose -f "$STAND_COMPOSE" ps 2>/dev/null || true
        '''
      }
    }

    // ---------------- CHECK (both modes) ----------------
    stage('Smoke test') {
      steps {
        sh 'bash scripts/smoke_test.sh "$SERVICE_URL" "$IMAGE_TAG"'
      }
    }
  }

  post {
    success { echo "SUCCESS: mode=${params.MODE}, version=${env.IMAGE_TAG}" }
    failure { echo "FAILED: mode=${params.MODE}. See the stage above for the reason." }
  }
}
